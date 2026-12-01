#include "QtRuntimeBridge.h"

#include <QApplication>
#include <QByteArray>
#include <QCloseEvent>
#include <QCoreApplication>
#include <QDataStream>
#include <QDrag>
#include <QDragEnterEvent>
#include <QDragMoveEvent>
#include <QDropEvent>
#include <QEvent>
#include <QGuiApplication>
#include <QKeyEvent>
#include <QMetaObject>
#include <QMimeData>
#include <QMouseEvent>
#include <QPoint>
#include <QPointF>
#include <QScreen>
#include <QString>
#include <QTabBar>
#include <QTabWidget>
#include <QWidget>

#include <sys/syscall.h>
#include <sys/types.h>
#include <unistd.h>

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <memory>
#include <mutex>
#include <new>
#include <limits>
#include <unordered_set>
#include <vector>

struct UltraQtWidgetHandle {
  QWidget *widget;
};

namespace {
void handle_close_event(UltraQtTabWindowHandle *window,
                        QCloseEvent *event) noexcept;
void emit_window_activation_event(UltraQtTabWindowHandle *window) noexcept;
}

struct UltraQtTabDragPayload {
  std::uint64_t root_token;
  std::uint64_t runtime_generation;
  std::uint64_t tab_token;
  std::uint64_t tab_generation;
  std::uint64_t source_window_token;
  std::uint64_t source_window_generation;
};

class UltraQtTabBar final : public QTabBar {
public:
  void bind(UltraQtTabWindowHandle *window) noexcept;
  void dropEventForTesting(QDropEvent *event) { dropEvent(event); }

protected:
  void mousePressEvent(QMouseEvent *event) override;
  void mouseMoveEvent(QMouseEvent *event) override;
  void mouseReleaseEvent(QMouseEvent *event) override;
  void dragEnterEvent(QDragEnterEvent *event) override;
  void dragMoveEvent(QDragMoveEvent *event) override;
  void dropEvent(QDropEvent *event) override;

private:
  bool decodePayload(const QMimeData *mime_data,
                     UltraQtTabDragPayload *out_payload,
                     UltraQtTabWindowHandle **out_source,
                     UltraQtTabHandle **out_tab) const noexcept;
  void beginDrag(int tab_index);
  int insertionIndex(const QPoint &position) const noexcept;

  UltraQtTabWindowHandle *window_ = nullptr;
  QPoint press_position_;
  int pressed_tab_index_ = -1;
};

class UltraQtTabWidget final : public QTabWidget {
public:
  UltraQtTabWidget() : QTabWidget(nullptr) {
    setTabBar(new UltraQtTabBar());
    setMovable(false);
    setTabsClosable(true);
    setAttribute(Qt::WA_DeleteOnClose, false);
  }

  void bind(UltraQtTabWindowHandle *window) noexcept {
    window_ = window;
    static_cast<UltraQtTabBar *>(tabBar())->bind(window);
  }

protected:
  bool event(QEvent *event) override {
    const bool handled = QTabWidget::event(event);
    if (event != nullptr && event->type() == QEvent::WindowActivate) {
      emit_window_activation_event(window_);
    }
    return handled;
  }

  void closeEvent(QCloseEvent *event) override {
    handle_close_event(window_, event);
  }

private:
  UltraQtTabWindowHandle *window_ = nullptr;
};

struct UltraQtTabRootHandle {
  std::uint64_t root_token;
  std::uint64_t runtime_generation;
  std::uint64_t callback_context_token;
  UltraQtTabEventCallback callback;
  bool terminal;
  std::uint32_t callback_depth;
  std::uint64_t event_sequence;
  std::unordered_set<UltraQtTabWindowHandle *> windows;
  std::unordered_set<UltraQtTabHandle *> tabs;
};

struct UltraQtTabWindowHandle {
  UltraQtTabRootHandle *root;
  std::uint64_t window_token;
  std::uint64_t window_generation;
  UltraQtTabWidget *widget;
  std::uint64_t suppression_depth;
  bool pending_external_close;
  std::uint64_t pending_external_close_event_sequence;
  std::uint64_t cancel_pending_close_after_callback_sequence;
  bool internal_retirement_authorized;
  bool retired;
  std::uint64_t native_instance_id;
  std::uint64_t activation_request_count;
};

struct UltraQtTabHandle {
  UltraQtTabRootHandle *root;
  std::uint64_t tab_token;
  std::uint64_t tab_generation;
  QString title;
  QWidget *page;
  UltraQtTabWindowHandle *owner_window;
  std::uint64_t page_instance_id;
};

namespace {

constexpr char kUltraQtTabDragMimeType[] = "application/x-ultra-window-tab-v1";
constexpr std::int32_t kUltraQtTabEventWindowTabTransferred = 6;
constexpr std::int32_t kUltraQtTabEventTabTornOut = 7;
constexpr std::int32_t kUltraQtTabEventWindowActivated = 8;

class DragReleaseTracker final : public QObject {
public:
  bool saw_left_release = false;
  bool saw_escape = false;
  QPoint global_position;

protected:
  bool eventFilter(QObject *watched, QEvent *event) override {
    if (event != nullptr && event->type() == QEvent::KeyPress &&
        static_cast<QKeyEvent *>(event)->key() == Qt::Key_Escape) {
      saw_escape = true;
    } else if (event != nullptr &&
               event->type() == QEvent::MouseButtonRelease) {
      auto *mouse_event = static_cast<QMouseEvent *>(event);
      if (mouse_event->button() == Qt::LeftButton &&
          mouse_event->source() == Qt::MouseEventNotSynthesized) {
        saw_left_release = true;
        global_position = mouse_event->globalPosition().toPoint();
      }
    }
    return QObject::eventFilter(watched, event);
  }
};

struct OutsideReleaseFacts {
  bool ignored_action;
  bool has_drag_target;
  bool saw_nonsynthesized_left_release;
  bool saw_escape;
  bool has_screen;
  bool has_widget_at_release;
};

bool is_positive_outside_release(const OutsideReleaseFacts &facts) noexcept {
  if (!facts.ignored_action || facts.has_drag_target ||
      !facts.saw_nonsynthesized_left_release || facts.saw_escape ||
      !facts.has_screen) {
    return false;
  }
  // Fail closed unless Qt positively reports that no widget in this process
  // occupies the release point. A cancelled drag does not produce this fact.
  return !facts.has_widget_at_release;
}

bool is_positive_outside_release(const DragReleaseTracker &tracker,
                                 Qt::DropAction action,
                                 QObject *drag_target) noexcept {
  const bool has_screen =
      QGuiApplication::screenAt(tracker.global_position) != nullptr;
  const bool has_widget_at_release =
      QApplication::widgetAt(tracker.global_position) != nullptr;
  return is_positive_outside_release(OutsideReleaseFacts{
      action == Qt::IgnoreAction,
      drag_target != nullptr,
      tracker.saw_left_release,
      tracker.saw_escape,
      has_screen,
      has_widget_at_release});
}

enum class AppState { never_created, live, destroyed };

AppState state = AppState::never_created;
QApplication *application = nullptr;
std::mutex application_mutex;
int app_argc = 1;
char app_name[] = "Ultra Qt Runtime";
char *app_argv[] = {app_name, nullptr};
std::vector<std::unique_ptr<UltraQtWidgetHandle>> handle_tombstones;
std::unordered_set<UltraQtWidgetHandle *> live_handles;
std::vector<std::unique_ptr<UltraQtTabRootHandle>> tab_root_tombstones;
std::vector<std::unique_ptr<UltraQtTabWindowHandle>> tab_window_tombstones;
std::vector<std::unique_ptr<UltraQtTabHandle>> tab_tombstones;
std::unordered_set<UltraQtTabRootHandle *> live_tab_roots;
std::unordered_set<UltraQtTabWindowHandle *> live_tab_windows;
std::unordered_set<UltraQtTabHandle *> live_tabs;
std::uint64_t app_creations = 0;
std::uint64_t app_destructions = 0;
std::uint64_t next_native_instance_id = 1;

bool is_process_entry_thread() noexcept {
  // Linux assigns the process ID to its initial thread's kernel TID. This
  // check uses no Qt API and does not create or inspect any Qt object.
  return static_cast<pid_t>(::syscall(SYS_gettid)) == ::getpid();
}

UltraQtStatus live_application_status() noexcept {
  if (state == AppState::never_created) {
    return ULTRA_QT_NO_APPLICATION;
  }
  if (state == AppState::destroyed) {
    return ULTRA_QT_ALREADY_DESTROYED;
  }
  return application == nullptr ? ULTRA_QT_CREATE_FAILED : ULTRA_QT_OK;
}

bool is_live(const UltraQtTabRootHandle *root) noexcept {
  return root != nullptr &&
         live_tab_roots.find(const_cast<UltraQtTabRootHandle *>(root)) !=
             live_tab_roots.end();
}

bool is_live(const UltraQtTabWindowHandle *window) noexcept {
  return window != nullptr &&
         live_tab_windows.find(const_cast<UltraQtTabWindowHandle *>(window)) !=
             live_tab_windows.end();
}

bool is_live(const UltraQtTabHandle *tab) noexcept {
  return tab != nullptr &&
         live_tabs.find(const_cast<UltraQtTabHandle *>(tab)) != live_tabs.end();
}

bool has_tab_identity(const UltraQtTabRootHandle *root, std::uint64_t token,
                      std::uint64_t generation) noexcept {
  return std::any_of(root->tabs.cbegin(), root->tabs.cend(),
                     [token, generation](const UltraQtTabHandle *tab) {
                       return tab->tab_token == token &&
                              tab->tab_generation == generation;
                     });
}

bool has_window_identity(const UltraQtTabRootHandle *root,
                         std::uint64_t token,
                         std::uint64_t generation) noexcept {
  return std::any_of(root->windows.cbegin(), root->windows.cend(),
                     [token, generation](
                         const UltraQtTabWindowHandle *window) {
                       return window->window_token == token &&
                              window->window_generation == generation;
                     });
}

bool can_mutate(const UltraQtTabRootHandle *root) noexcept {
  return root->callback_depth == 0;
}

std::uint64_t allocate_native_instance_id() noexcept {
  if (next_native_instance_id == 0 ||
      next_native_instance_id == std::numeric_limits<std::uint64_t>::max()) {
    return 0;
  }
  return next_native_instance_id++;
}

class SuppressionScope final {
public:
  explicit SuppressionScope(UltraQtTabWindowHandle *window) noexcept
      : window_(window) {
    ++window_->suppression_depth;
  }

  ~SuppressionScope() { --window_->suppression_depth; }

  SuppressionScope(const SuppressionScope &) = delete;
  SuppressionScope &operator=(const SuppressionScope &) = delete;

private:
  UltraQtTabWindowHandle *window_;
};

class CallbackDepthScope final {
public:
  explicit CallbackDepthScope(UltraQtTabRootHandle *root) noexcept
      : root_(root) {
    ++root_->callback_depth;
  }

  ~CallbackDepthScope() { --root_->callback_depth; }

  CallbackDepthScope(const CallbackDepthScope &) = delete;
  CallbackDepthScope &operator=(const CallbackDepthScope &) = delete;

private:
  UltraQtTabRootHandle *root_;
};

UltraQtTabHandle *tab_at_index(UltraQtTabWindowHandle *window,
                               int index) noexcept {
  if (index < 0 || index >= window->widget->count()) {
    return nullptr;
  }
  QWidget *page = window->widget->widget(index);
  UltraQtTabHandle *resolved = nullptr;
  for (auto *tab : window->root->tabs) {
    if (tab->owner_window == window && tab->page == page) {
      if (resolved != nullptr) {
        return nullptr;
      }
      resolved = tab;
    }
  }
  return resolved;
}

UltraQtTabWindowHandle *window_by_identity(UltraQtTabRootHandle *root,
                                           std::uint64_t token,
                                           std::uint64_t generation) noexcept {
  for (auto *window : root->windows) {
    if (window->window_token == token &&
        window->window_generation == generation) {
      return window;
    }
  }
  return nullptr;
}

UltraQtTabHandle *tab_by_identity(UltraQtTabRootHandle *root,
                                  std::uint64_t token,
                                  std::uint64_t generation) noexcept {
  for (auto *tab : root->tabs) {
    if (tab->tab_token == token && tab->tab_generation == generation) {
      return tab;
    }
  }
  return nullptr;
}

QByteArray encode_drag_payload(const UltraQtTabDragPayload &payload) {
  QByteArray bytes;
  QDataStream stream(&bytes, QIODevice::WriteOnly);
  stream.setByteOrder(QDataStream::LittleEndian);
  stream.setVersion(QDataStream::Qt_6_0);
  stream << static_cast<quint64>(payload.root_token)
         << static_cast<quint64>(payload.runtime_generation)
         << static_cast<quint64>(payload.tab_token)
         << static_cast<quint64>(payload.tab_generation)
         << static_cast<quint64>(payload.source_window_token)
         << static_cast<quint64>(payload.source_window_generation);
  return stream.status() == QDataStream::Ok ? bytes : QByteArray{};
}

bool decode_drag_payload(const QMimeData *mime_data,
                         UltraQtTabDragPayload *out_payload) {
  if (mime_data == nullptr || out_payload == nullptr ||
      !mime_data->hasFormat(kUltraQtTabDragMimeType)) {
    return false;
  }
  QByteArray bytes = mime_data->data(kUltraQtTabDragMimeType);
  if (bytes.size() != static_cast<qsizetype>(6 * sizeof(std::uint64_t))) {
    return false;
  }
  QDataStream stream(&bytes, QIODevice::ReadOnly);
  stream.setByteOrder(QDataStream::LittleEndian);
  stream.setVersion(QDataStream::Qt_6_0);
  quint64 values[6]{};
  for (auto &value : values) {
    stream >> value;
  }
  if (stream.status() != QDataStream::Ok || !stream.atEnd()) {
    return false;
  }
  *out_payload = UltraQtTabDragPayload{
      values[0], values[1], values[2], values[3], values[4], values[5]};
  return true;
}

bool emit_tab_event(UltraQtTabWindowHandle *window, std::int32_t kind,
                    UltraQtTabHandle *tab, std::int32_t from_index,
                    std::int32_t to_index) noexcept {
  if (!is_process_entry_thread() || !is_live(window)) {
    return false;
  }
  auto *root = window->root;
  if (!is_live(root) || root->terminal || root->callback == nullptr ||
      root->callback_depth == std::numeric_limits<std::uint32_t>::max() ||
      root->event_sequence == std::numeric_limits<std::uint64_t>::max()) {
    return false;
  }

  const auto callback = root->callback;
  const std::uint64_t context_token = root->callback_context_token;
  const UltraQtTabEvent event{
      kind,
      ++root->event_sequence,
      root->root_token,
      root->runtime_generation,
      window->window_token,
      window->window_generation,
      tab == nullptr ? 0 : tab->tab_token,
      tab == nullptr ? 0 : tab->tab_generation,
      from_index,
      to_index,
      kind == kUltraQtTabEventTabTornOut ? window->window_token : 0,
      kind == kUltraQtTabEventTabTornOut ? window->window_generation : 0,
      0,
      0,
      kind == kUltraQtTabEventTabTornOut ? from_index : -1,
      -1};

  if (kind == ULTRA_QT_TAB_EVENT_WINDOW_CLOSE_REQUESTED) {
    window->pending_external_close_event_sequence = event.event_sequence;
  }

  {
    CallbackDepthScope callback_depth(root);
    try {
      callback(context_token, &event);
    } catch (...) {
      // A foreign callback must never unwind through Qt's signal/event stack.
    }
  }

  // If Qt could not queue close settlement, clear only this close latch after
  // the callback has returned and native callback depth has reached zero.
  if (kind == ULTRA_QT_TAB_EVENT_WINDOW_CLOSE_REQUESTED &&
      window->pending_external_close_event_sequence == event.event_sequence &&
      window->cancel_pending_close_after_callback_sequence ==
          event.event_sequence) {
    window->pending_external_close = false;
    window->pending_external_close_event_sequence = 0;
    window->cancel_pending_close_after_callback_sequence = 0;
  }
  return true;
}

void emit_window_activation_event(
    UltraQtTabWindowHandle *window) noexcept {
  if (!is_live(window) || window->retired || window->root->terminal) {
    return;
  }
  emit_tab_event(window, kUltraQtTabEventWindowActivated, nullptr, -1, -1);
}

bool emit_transfer_event(UltraQtTabWindowHandle *source,
                         UltraQtTabWindowHandle *destination,
                         UltraQtTabHandle *tab, std::int32_t source_index,
                         std::int32_t destination_index) noexcept {
  if (!is_process_entry_thread() || !is_live(source) ||
      !is_live(destination) || !is_live(tab) || source == destination) {
    return false;
  }
  auto *root = source->root;
  if (!is_live(root) || root->terminal || root->callback == nullptr ||
      source->root != destination->root || tab->root != root ||
      tab->owner_window != source || source->retired || destination->retired ||
      root->callback_depth == std::numeric_limits<std::uint32_t>::max() ||
      root->event_sequence == std::numeric_limits<std::uint64_t>::max()) {
    return false;
  }

  const auto callback = root->callback;
  const std::uint64_t context_token = root->callback_context_token;
  const UltraQtTabEvent event{
      kUltraQtTabEventWindowTabTransferred,
      ++root->event_sequence,
      root->root_token,
      root->runtime_generation,
      0,
      0,
      tab->tab_token,
      tab->tab_generation,
      -1,
      -1,
      source->window_token,
      source->window_generation,
      destination->window_token,
      destination->window_generation,
      source_index,
      destination_index};

  CallbackDepthScope callback_depth(root);
  try {
    callback(context_token, &event);
  } catch (...) {
    // A foreign callback must never unwind through Qt's drop-event stack.
  }
  return true;
}

void connect_tab_signals(UltraQtTabWindowHandle *window) {
  QObject::connect(window->widget, &QTabWidget::currentChanged,
                   window->widget, [window](int index) {
                     if (!is_live(window) ||
                         window->suppression_depth != 0 ||
                         window->root->terminal || window->retired) {
                       return;
                     }
                     UltraQtTabHandle *tab =
                         index < 0 ? nullptr : tab_at_index(window, index);
                     if (index >= 0 && tab == nullptr) {
                       return;
                     }
                     emit_tab_event(window,
                                    ULTRA_QT_TAB_EVENT_CURRENT_CHANGED, tab,
                                    -1, index);
                   });
  QObject::connect(window->widget->tabBar(), &QTabBar::tabMoved,
                   window->widget, [window](int from_index, int to_index) {
                     if (!is_live(window) ||
                         window->suppression_depth != 0 ||
                         window->root->terminal || window->retired) {
                       return;
                     }
                     UltraQtTabHandle *tab =
                         tab_at_index(window, to_index);
                     if (tab == nullptr || from_index < 0 ||
                         from_index >= window->widget->count()) {
                       return;
                     }
                     emit_tab_event(window, ULTRA_QT_TAB_EVENT_MOVED, tab,
                                    from_index, to_index);
                   });
  QObject::connect(window->widget, &QTabWidget::tabCloseRequested,
                   window->widget, [window](int index) {
                     if (!is_live(window) ||
                         window->suppression_depth != 0 ||
                         window->root->terminal || window->retired) {
                       return;
                     }
                     UltraQtTabHandle *tab = tab_at_index(window, index);
                     if (tab == nullptr) {
                       return;
                     }
                     emit_tab_event(window,
                                    ULTRA_QT_TAB_EVENT_CLOSE_REQUESTED, tab,
                                    -1, index);
                   });
}

} // namespace

void UltraQtTabBar::bind(UltraQtTabWindowHandle *window) noexcept {
  window_ = window;
  setAcceptDrops(true);
}

void UltraQtTabBar::mousePressEvent(QMouseEvent *event) {
  if (event != nullptr && event->button() == Qt::LeftButton) {
    press_position_ = event->position().toPoint();
    pressed_tab_index_ = tabAt(press_position_);
  } else {
    pressed_tab_index_ = -1;
  }
  QTabBar::mousePressEvent(event);
}

void UltraQtTabBar::mouseMoveEvent(QMouseEvent *event) {
  if (event != nullptr && pressed_tab_index_ >= 0 &&
      event->buttons().testFlag(Qt::LeftButton) &&
      (event->position().toPoint() - press_position_).manhattanLength() >=
          QApplication::startDragDistance()) {
    const int source_index = pressed_tab_index_;
    pressed_tab_index_ = -1;
    beginDrag(source_index);
    event->accept();
    return;
  }
  QTabBar::mouseMoveEvent(event);
}

void UltraQtTabBar::mouseReleaseEvent(QMouseEvent *event) {
  pressed_tab_index_ = -1;
  QTabBar::mouseReleaseEvent(event);
}

bool UltraQtTabBar::decodePayload(
    const QMimeData *mime_data, UltraQtTabDragPayload *out_payload,
    UltraQtTabWindowHandle **out_source, UltraQtTabHandle **out_tab) const noexcept {
  if (!is_live(window_) || window_->root->terminal || window_->retired ||
      out_payload == nullptr || out_source == nullptr || out_tab == nullptr) {
    return false;
  }
  UltraQtTabDragPayload payload{};
  try {
    if (!decode_drag_payload(mime_data, &payload)) {
      return false;
    }
  } catch (...) {
    return false;
  }
  auto *root = window_->root;
  if (!is_live(root) || root->terminal ||
      payload.root_token != root->root_token ||
      payload.runtime_generation != root->runtime_generation) {
    return false;
  }
  UltraQtTabWindowHandle *source = window_by_identity(
      root, payload.source_window_token, payload.source_window_generation);
  UltraQtTabHandle *tab = tab_by_identity(
      root, payload.tab_token, payload.tab_generation);
  if (!is_live(source) || !is_live(tab) || source->root != root ||
      source->retired || tab->root != root || tab->owner_window != source) {
    return false;
  }
  *out_payload = payload;
  *out_source = source;
  *out_tab = tab;
  return true;
}

int UltraQtTabBar::insertionIndex(const QPoint &position) const noexcept {
  const int count = this->count();
  const int index = tabAt(position);
  if (index < 0) {
    return count;
  }
  const QRect rectangle = tabRect(index);
  const int center = rectangle.center().x();
  const bool rightToLeft = layoutDirection() == Qt::RightToLeft;
  const bool after = rightToLeft ? position.x() < center : position.x() >= center;
  return index + (after ? 1 : 0);
}

void UltraQtTabBar::dragEnterEvent(QDragEnterEvent *event) {
  UltraQtTabDragPayload payload{};
  UltraQtTabWindowHandle *source = nullptr;
  UltraQtTabHandle *tab = nullptr;
  if (event != nullptr && decodePayload(event->mimeData(), &payload, &source, &tab)) {
    event->setDropAction(Qt::MoveAction);
    event->accept();
    return;
  }
  if (event != nullptr) {
    event->ignore();
  }
}

void UltraQtTabBar::dragMoveEvent(QDragMoveEvent *event) {
  UltraQtTabDragPayload payload{};
  UltraQtTabWindowHandle *source = nullptr;
  UltraQtTabHandle *tab = nullptr;
  if (event != nullptr && decodePayload(event->mimeData(), &payload, &source, &tab)) {
    event->setDropAction(Qt::MoveAction);
    event->accept();
    return;
  }
  if (event != nullptr) {
    event->ignore();
  }
}

void UltraQtTabBar::dropEvent(QDropEvent *event) {
  UltraQtTabDragPayload payload{};
  UltraQtTabWindowHandle *source = nullptr;
  UltraQtTabHandle *tab = nullptr;
  if (event == nullptr ||
      !decodePayload(event->mimeData(), &payload, &source, &tab)) {
    if (event != nullptr) {
      event->ignore();
    }
    return;
  }

  const int sourceIndex = source->widget->indexOf(tab->page);
  if (sourceIndex < 0) {
    event->ignore();
    return;
  }
  const int destinationIndex = insertionIndex(event->position().toPoint());
  if (source == window_) {
    int adjustedIndex = destinationIndex;
    if (sourceIndex < adjustedIndex) {
      --adjustedIndex;
    }
    adjustedIndex = std::clamp(adjustedIndex, 0, count() - 1);
    if (adjustedIndex != sourceIndex) {
      moveTab(sourceIndex, adjustedIndex);
    }
    event->setDropAction(Qt::MoveAction);
    event->accept();
    return;
  }

  if (!emit_transfer_event(source, window_, tab, sourceIndex,
                           destinationIndex)) {
    event->ignore();
    return;
  }
  event->setDropAction(Qt::MoveAction);
  event->accept();
}

void UltraQtTabBar::beginDrag(int tab_index) {
  if (!is_live(window_) || window_->root->terminal || window_->retired) {
    return;
  }
  UltraQtTabHandle *tab = tab_at_index(window_, tab_index);
  auto *root = window_->root;
  if (tab == nullptr || !is_live(root) || tab->root != root ||
      tab->owner_window != window_) {
    return;
  }

  const UltraQtTabDragPayload payload{
      root->root_token,
      root->runtime_generation,
      tab->tab_token,
      tab->tab_generation,
      window_->window_token,
      window_->window_generation};
  const QByteArray encoded = encode_drag_payload(payload);
  if (encoded.isEmpty()) {
    return;
  }

  auto *mime_data = new QMimeData();
  mime_data->setData(kUltraQtTabDragMimeType, encoded);
  QDrag drag(this);
  drag.setMimeData(mime_data);
  DragReleaseTracker release_tracker;
  QObject *application_object = QCoreApplication::instance();
  if (application_object == nullptr) {
    return;
  }
  application_object->installEventFilter(&release_tracker);
  const Qt::DropAction action = drag.exec(Qt::MoveAction, Qt::MoveAction);
  application_object->removeEventFilter(&release_tracker);

  if (is_positive_outside_release(release_tracker, action, drag.target())) {
    const int currentIndex = window_->widget->indexOf(tab->page);
    if (currentIndex >= 0) {
      emit_tab_event(window_, kUltraQtTabEventTabTornOut, tab, currentIndex, -1);
    }
  }
}

namespace {

void handle_close_event(UltraQtTabWindowHandle *window,
                        QCloseEvent *event) noexcept {
  if (event == nullptr) {
    return;
  }
  event->ignore();
  if (!is_live(window)) {
    return;
  }
  if (window->internal_retirement_authorized) {
    window->internal_retirement_authorized = false;
    window->pending_external_close = false;
    window->pending_external_close_event_sequence = 0;
    window->cancel_pending_close_after_callback_sequence = 0;
    window->retired = true;
    event->accept();
    return;
  }
  auto *root = window->root;
  if (!is_live(root) || root->terminal || root->callback == nullptr ||
      window->retired || window->pending_external_close) {
    return;
  }
  window->pending_external_close = true;
  if (!emit_tab_event(window, ULTRA_QT_TAB_EVENT_WINDOW_CLOSE_REQUESTED,
                      nullptr, -1, -1)) {
    window->pending_external_close = false;
    window->pending_external_close_event_sequence = 0;
    window->cancel_pending_close_after_callback_sequence = 0;
  }
}

void emit_marker(const char *name,
                 QWidget *observed_widget = nullptr,
                 const int32_t *exit_code = nullptr) noexcept {
  const auto *instance = QCoreApplication::instance();
  const auto widget_count = application ? QApplication::allWidgets().size() : 0;
  QList<QWidget *> top_level_widgets;
  if (application != nullptr) {
    top_level_widgets = QApplication::topLevelWidgets();
  }
  const auto top_levels = top_level_widgets.size();
  const auto visible_top_levels =
      std::count_if(top_level_widgets.cbegin(), top_level_widgets.cend(),
                    [](const QWidget *widget) {
                      return widget != nullptr && widget->isVisible();
                    });
  const QByteArray platform =
      application ? QGuiApplication::platformName().toUtf8() : QByteArray("none");
  const QByteArray title_hex =
      observed_widget ? observed_widget->windowTitle().toUtf8().toHex()
                      : QByteArray("-");
  std::fprintf(stderr,
               "ULTRA_QT_MARKER %s app_creations=%llu app_destructions=%llu "
               "live_handles=%zu qt_widgets=%lld qt_top_levels=%lld "
               "qt_visible_top_levels=%lld qcore_instance=%s qt_platform=%s "
               "window_title_utf8_hex=%s window_width=%d window_height=%d",
               name,
               static_cast<unsigned long long>(app_creations),
               static_cast<unsigned long long>(app_destructions),
               live_handles.size(), static_cast<long long>(widget_count),
               static_cast<long long>(top_levels),
               static_cast<long long>(visible_top_levels),
               instance ? "present" : "null", platform.constData(),
               title_hex.constData(),
               observed_widget ? observed_widget->width() : 0,
               observed_widget ? observed_widget->height() : 0);
  if (exit_code != nullptr) {
    std::fprintf(stderr, " exit_code=%d", *exit_code);
  }
  std::fputc('\n', stderr);
  std::fflush(stderr);
}

} // namespace

extern "C" UltraQtStatus ultra_qt_app_create(void) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  try {
    std::lock_guard<std::mutex> lock(application_mutex);
    if (state == AppState::live) {
      return ULTRA_QT_ALREADY_CREATED;
    }
    if (state == AppState::destroyed) {
      return ULTRA_QT_ALREADY_DESTROYED;
    }
    if (QCoreApplication::instance() != nullptr) {
      return ULTRA_QT_FOREIGN_APPLICATION_PRESENT;
    }

    app_argc = 1;
    app_argv[0] = app_name;
    app_argv[1] = nullptr;
    std::unique_ptr<QApplication> candidate(new QApplication(app_argc, app_argv));
    application = candidate.release();
    state = AppState::live;
    ++app_creations;
    emit_marker("APP_CREATED");
    return ULTRA_QT_OK;
  } catch (...) {
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus ultra_qt_app_destroy(void) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  try {
    std::lock_guard<std::mutex> lock(application_mutex);
    if (state == AppState::never_created) {
      return ULTRA_QT_NO_APPLICATION;
    }
    if (state == AppState::destroyed) {
      return ULTRA_QT_ALREADY_DESTROYED;
    }
    if (!live_handles.empty() || !live_tab_roots.empty() ||
        !live_tab_windows.empty() || !live_tabs.empty() ||
        !QApplication::allWidgets().isEmpty()) {
      return ULTRA_QT_WIDGETS_LIVE;
    }

    delete application;
    application = nullptr;
    if (QCoreApplication::instance() != nullptr) {
      state = AppState::destroyed;
      return ULTRA_QT_CREATE_FAILED;
    }
    state = AppState::destroyed;
    ++app_destructions;
    emit_marker("APP_DESTROYED");
    return ULTRA_QT_OK;
  } catch (...) {
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus ultra_qt_app_exec(int32_t *out_exit_code) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  const UltraQtStatus lifecycle_status = live_application_status();
  if (lifecycle_status != ULTRA_QT_OK) {
    return lifecycle_status;
  }
  if (out_exit_code == nullptr) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  try {
    emit_marker("APP_EXEC_ENTERED");
    const int32_t result = static_cast<int32_t>(application->exec());
    *out_exit_code = result;
    emit_marker("APP_EXEC_RETURNED", nullptr, &result);
    return ULTRA_QT_OK;
  } catch (...) {
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus ultra_qt_app_request_quit(void) {
  try {
    std::lock_guard<std::mutex> lock(application_mutex);
    const UltraQtStatus lifecycle_status = live_application_status();
    if (lifecycle_status != ULTRA_QT_OK) {
      return lifecycle_status;
    }
    const bool queued = QMetaObject::invokeMethod(
        application,
        [] {
          emit_marker("QUIT_DELIVERED");
          QCoreApplication::exit(0);
        },
        Qt::QueuedConnection);
    return queued ? ULTRA_QT_OK : ULTRA_QT_CREATE_FAILED;
  } catch (...) {
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus ultra_qt_widget_create(
    UltraQtWidgetHandle **out_handle) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (out_handle == nullptr) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  *out_handle = nullptr;
  try {
    if (state != AppState::live || application == nullptr) {
      return ULTRA_QT_NO_APPLICATION;
    }

    std::unique_ptr<UltraQtWidgetHandle> token(new UltraQtWidgetHandle{nullptr});
    auto *raw_token = token.get();
    handle_tombstones.push_back(std::move(token));

    std::unique_ptr<QWidget> widget(new QWidget());
    raw_token->widget = widget.get();
    const auto insertion = live_handles.insert(raw_token);
    if (!insertion.second) {
      raw_token->widget = nullptr;
      return ULTRA_QT_CREATE_FAILED;
    }
    widget.release();
    *out_handle = raw_token;
    emit_marker("WIDGET_CREATED");
    return ULTRA_QT_OK;
  } catch (...) {
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus ultra_qt_widget_show(UltraQtWidgetHandle *handle) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  const UltraQtStatus lifecycle_status = live_application_status();
  if (lifecycle_status != ULTRA_QT_OK) {
    return lifecycle_status;
  }
  const auto found = live_handles.find(handle);
  if (handle == nullptr || found == live_handles.end()) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  try {
    QWidget *widget = handle->widget;
    widget->show();
    emit_marker("WIDGET_SHOWN", widget);
    return ULTRA_QT_OK;
  } catch (...) {
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus ultra_qt_widget_set_window_title(
    UltraQtWidgetHandle *handle, const char *utf8_title) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  const UltraQtStatus lifecycle_status = live_application_status();
  if (lifecycle_status != ULTRA_QT_OK) {
    return lifecycle_status;
  }
  const auto found = live_handles.find(handle);
  if (handle == nullptr || found == live_handles.end()) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (utf8_title == nullptr) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  try {
    QWidget *widget = handle->widget;
    widget->setWindowTitle(QString::fromUtf8(utf8_title));
    emit_marker("WIDGET_TITLE_SET", widget);
    return ULTRA_QT_OK;
  } catch (...) {
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus ultra_qt_widget_resize(
    UltraQtWidgetHandle *handle, int32_t width, int32_t height) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  const UltraQtStatus lifecycle_status = live_application_status();
  if (lifecycle_status != ULTRA_QT_OK) {
    return lifecycle_status;
  }
  const auto found = live_handles.find(handle);
  if (handle == nullptr || found == live_handles.end()) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (width <= 0 || height <= 0) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  try {
    QWidget *widget = handle->widget;
    widget->resize(width, height);
    emit_marker("WIDGET_RESIZED", widget);
    return ULTRA_QT_OK;
  } catch (...) {
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus ultra_qt_widget_destroy(
    UltraQtWidgetHandle **inout_handle) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  try {
    if (inout_handle == nullptr || *inout_handle == nullptr) {
      return ULTRA_QT_INVALID_HANDLE;
    }
    auto *handle = *inout_handle;
    const auto found = live_handles.find(handle);
    if (found == live_handles.end()) {
      return ULTRA_QT_INVALID_HANDLE;
    }

    delete handle->widget;
    handle->widget = nullptr;
    live_handles.erase(found);
    *inout_handle = nullptr;
    emit_marker("WIDGET_DESTROYED");
    return ULTRA_QT_OK;
  } catch (...) {
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus ultra_qt_tab_root_create(
    std::uint64_t root_token, std::uint64_t runtime_generation,
    std::uint64_t callback_context_token, UltraQtTabEventCallback callback,
    UltraQtTabRootHandle **out_root) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (out_root == nullptr) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  *out_root = nullptr;
  const UltraQtStatus lifecycle_status = live_application_status();
  if (lifecycle_status != ULTRA_QT_OK) {
    return lifecycle_status;
  }
  if (root_token == 0 || runtime_generation == 0 ||
      (callback == nullptr && callback_context_token != 0)) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }

  try {
    std::unique_ptr<UltraQtTabRootHandle> handle(new UltraQtTabRootHandle{
        root_token, runtime_generation, callback_context_token, callback,
        false, 0, 0, {}, {}});
    auto *raw_handle = handle.get();
    tab_root_tombstones.push_back(std::move(handle));
    if (!live_tab_roots.insert(raw_handle).second) {
      return ULTRA_QT_CREATE_FAILED;
    }
    *out_root = raw_handle;
    return ULTRA_QT_OK;
  } catch (...) {
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus
ultra_qt_tab_root_begin_teardown(UltraQtTabRootHandle *root) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(root)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (!can_mutate(root)) {
    return ULTRA_QT_CALLBACK_ACTIVE;
  }
  root->terminal = true;
  root->callback = nullptr;
  root->callback_context_token = 0;
  for (auto *window : root->windows) {
    window->pending_external_close = false;
    window->pending_external_close_event_sequence = 0;
    window->cancel_pending_close_after_callback_sequence = 0;
    window->internal_retirement_authorized = false;
  }
  return ULTRA_QT_OK;
}

extern "C" UltraQtStatus
ultra_qt_tab_root_destroy(UltraQtTabRootHandle **inout_root) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (inout_root == nullptr || !is_live(*inout_root)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  auto *root = *inout_root;
  if (!can_mutate(root)) {
    return ULTRA_QT_CALLBACK_ACTIVE;
  }
  if (!root->windows.empty() || !root->tabs.empty()) {
    return ULTRA_QT_WIDGETS_LIVE;
  }
  root->callback = nullptr;
  root->callback_context_token = 0;
  live_tab_roots.erase(root);
  *inout_root = nullptr;
  return ULTRA_QT_OK;
}

extern "C" UltraQtStatus ultra_qt_tab_root_queue_settlement(
    UltraQtTabRootHandle *root, std::uint64_t event_sequence) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(root)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  const UltraQtStatus lifecycle_status = live_application_status();
  if (lifecycle_status != ULTRA_QT_OK) {
    return lifecycle_status;
  }
  if (root->terminal || root->callback == nullptr ||
      root->callback_context_token == 0 || event_sequence == 0 ||
      event_sequence > root->event_sequence) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }

  const auto mark_close_cancel_after_callback = [root, event_sequence]() noexcept {
    for (auto *window : root->windows) {
      if (window->pending_external_close &&
          window->pending_external_close_event_sequence == event_sequence) {
        window->cancel_pending_close_after_callback_sequence = event_sequence;
        return;
      }
    }
  };

  try {
    const bool queued = QMetaObject::invokeMethod(
        application,
        [root, event_sequence] {
          if (!is_live(root) || root->terminal || root->callback == nullptr ||
              root->callback_context_token == 0 ||
              event_sequence > root->event_sequence) {
            return;
          }

          const auto callback = root->callback;
          const std::uint64_t context_token = root->callback_context_token;
          const UltraQtTabEvent event{
              ULTRA_QT_TAB_EVENT_SETTLEMENT_READY,
              event_sequence,
              root->root_token,
              root->runtime_generation,
              0,
              0,
              0,
              0,
              -1,
              -1,
              0,
              0,
              0,
              0,
              -1,
              -1};
          try {
            // This queued event runs after the originating Qt signal stack;
            // callback_depth intentionally remains zero for Swift settlement.
            callback(context_token, &event);
          } catch (...) {
            // A foreign callback must never unwind through Qt's event loop.
          }
        },
        Qt::QueuedConnection);
    if (queued) {
      return ULTRA_QT_OK;
    }
    mark_close_cancel_after_callback();
    return ULTRA_QT_CREATE_FAILED;
  } catch (...) {
    mark_close_cancel_after_callback();
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus ultra_qt_tab_window_create(
    UltraQtTabRootHandle *root, std::uint64_t window_token,
    std::uint64_t window_generation, UltraQtTabWindowHandle **out_window) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (out_window == nullptr) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  *out_window = nullptr;
  const UltraQtStatus lifecycle_status = live_application_status();
  if (lifecycle_status != ULTRA_QT_OK) {
    return lifecycle_status;
  }
  if (!is_live(root)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (root->terminal || window_token == 0 || window_generation == 0 ||
      !can_mutate(root) ||
      has_window_identity(root, window_token, window_generation)) {
    return !can_mutate(root) ? ULTRA_QT_CALLBACK_ACTIVE
                             : ULTRA_QT_INVALID_ARGUMENT;
  }

  try {
    std::unique_ptr<UltraQtTabWindowHandle> handle(
        new UltraQtTabWindowHandle{root, window_token, window_generation,
                                   nullptr, 0, false, 0, 0, false, false, 0,
                                   0});
    auto *raw_handle = handle.get();
    tab_window_tombstones.push_back(std::move(handle));

    std::unique_ptr<UltraQtTabWidget> widget(new UltraQtTabWidget());
    raw_handle->native_instance_id = allocate_native_instance_id();
    if (raw_handle->native_instance_id == 0) {
      return ULTRA_QT_CREATE_FAILED;
    }
    raw_handle->widget = widget.get();
    widget->bind(raw_handle);
    connect_tab_signals(raw_handle);
    auto root_insert = root->windows.insert(raw_handle);
    if (!root_insert.second) {
      raw_handle->widget = nullptr;
      return ULTRA_QT_CREATE_FAILED;
    }
    try {
      if (!live_tab_windows.insert(raw_handle).second) {
        root->windows.erase(raw_handle);
        raw_handle->widget = nullptr;
        return ULTRA_QT_CREATE_FAILED;
      }
    } catch (...) {
      root->windows.erase(raw_handle);
      raw_handle->widget = nullptr;
      throw;
    }
    widget.release();
    *out_window = raw_handle;
    return ULTRA_QT_OK;
  } catch (...) {
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus
ultra_qt_tab_window_destroy(UltraQtTabWindowHandle **inout_window) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (inout_window == nullptr || !is_live(*inout_window)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  auto *window = *inout_window;
  if (!can_mutate(window->root)) {
    return ULTRA_QT_CALLBACK_ACTIVE;
  }
  if (window->widget->count() != 0) {
    return ULTRA_QT_WIDGETS_LIVE;
  }
  delete window->widget;
  window->widget = nullptr;
  window->root->windows.erase(window);
  live_tab_windows.erase(window);
  *inout_window = nullptr;
  return ULTRA_QT_OK;
}

extern "C" UltraQtStatus
ultra_qt_tab_window_show(UltraQtTabWindowHandle *window) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  const UltraQtStatus lifecycle_status = live_application_status();
  if (lifecycle_status != ULTRA_QT_OK) {
    return lifecycle_status;
  }
  if (!is_live(window)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (window->root->terminal || window->retired) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  if (!can_mutate(window->root)) {
    return ULTRA_QT_CALLBACK_ACTIVE;
  }
  try {
    window->widget->show();
    emit_marker("TAB_WINDOW_SHOWN", window->widget);
    return ULTRA_QT_OK;
  } catch (...) {
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus ultra_qt_tab_window_request_activation(
    UltraQtTabWindowHandle *window) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  const UltraQtStatus lifecycle_status = live_application_status();
  if (lifecycle_status != ULTRA_QT_OK) {
    return lifecycle_status;
  }
  if (!is_live(window)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (window->root->terminal || window->retired ||
      !window->widget->isVisible()) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  if (!can_mutate(window->root)) {
    return ULTRA_QT_CALLBACK_ACTIVE;
  }
  try {
    window->widget->raise();
    window->widget->activateWindow();
    if (window->activation_request_count !=
        std::numeric_limits<std::uint64_t>::max()) {
      ++window->activation_request_count;
    }
    return ULTRA_QT_OK;
  } catch (...) {
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus ultra_qt_tab_window_request_close(
    UltraQtTabWindowHandle *window) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  const UltraQtStatus lifecycle_status = live_application_status();
  if (lifecycle_status != ULTRA_QT_OK) {
    return lifecycle_status;
  }
  if (!is_live(window)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (window->retired) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  try {
    window->widget->close();
    return ULTRA_QT_OK;
  } catch (...) {
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus ultra_qt_tab_window_cancel_pending_close(
    UltraQtTabWindowHandle *window) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(window)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (!can_mutate(window->root)) {
    return ULTRA_QT_CALLBACK_ACTIVE;
  }
  window->pending_external_close = false;
  window->pending_external_close_event_sequence = 0;
  window->cancel_pending_close_after_callback_sequence = 0;
  return ULTRA_QT_OK;
}

extern "C" UltraQtStatus ultra_qt_tab_window_retire(
    UltraQtTabWindowHandle *window) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(window)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (!can_mutate(window->root)) {
    return ULTRA_QT_CALLBACK_ACTIVE;
  }
  if (window->retired) {
    return ULTRA_QT_OK;
  }
  if (window->widget->count() != 0) {
    return ULTRA_QT_WIDGETS_LIVE;
  }
  window->pending_external_close = false;
  window->pending_external_close_event_sequence = 0;
  window->cancel_pending_close_after_callback_sequence = 0;
  window->internal_retirement_authorized = true;
  try {
    window->widget->close();
    if (window->internal_retirement_authorized || !window->retired) {
      window->internal_retirement_authorized = false;
      return ULTRA_QT_CREATE_FAILED;
    }
    return ULTRA_QT_OK;
  } catch (...) {
    window->internal_retirement_authorized = false;
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus ultra_qt_tab_window_tab_count(
    UltraQtTabWindowHandle *window, std::int32_t *out_count) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(window)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (out_count == nullptr) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  *out_count = static_cast<std::int32_t>(window->widget->count());
  return ULTRA_QT_OK;
}

extern "C" UltraQtStatus ultra_qt_tab_window_tab_identity_at(
    UltraQtTabWindowHandle *window, std::int32_t index,
    std::uint64_t *out_tab_token, std::uint64_t *out_tab_generation) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(window)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (out_tab_token == nullptr || out_tab_generation == nullptr) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  UltraQtTabHandle *tab = tab_at_index(window, index);
  if (tab == nullptr) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  *out_tab_token = tab->tab_token;
  *out_tab_generation = tab->tab_generation;
  return ULTRA_QT_OK;
}

extern "C" UltraQtStatus ultra_qt_tab_window_current_index(
    UltraQtTabWindowHandle *window, std::int32_t *out_index) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(window)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (out_index == nullptr) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  *out_index = static_cast<std::int32_t>(window->widget->currentIndex());
  return ULTRA_QT_OK;
}

extern "C" UltraQtStatus ultra_qt_tab_window_is_visible(
    UltraQtTabWindowHandle *window, std::int32_t *out_is_visible) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(window)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (out_is_visible == nullptr) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  *out_is_visible = window->widget->isVisible() ? 1 : 0;
  return ULTRA_QT_OK;
}

extern "C" UltraQtStatus ultra_qt_tab_window_has_pending_close(
    UltraQtTabWindowHandle *window,
    std::int32_t *out_has_pending_close) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(window)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (out_has_pending_close == nullptr) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  *out_has_pending_close = window->pending_external_close ? 1 : 0;
  return ULTRA_QT_OK;
}

extern "C" UltraQtStatus ultra_qt_tab_window_native_instance_id(
    UltraQtTabWindowHandle *window, std::uint64_t *out_instance_id) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(window)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (out_instance_id == nullptr) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  *out_instance_id = window->native_instance_id;
  return ULTRA_QT_OK;
}

extern "C" UltraQtStatus ultra_qt_tab_create(
    UltraQtTabRootHandle *root, std::uint64_t tab_token,
    std::uint64_t tab_generation, const char *utf8_title,
    UltraQtTabHandle **out_tab) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (out_tab == nullptr) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  *out_tab = nullptr;
  const UltraQtStatus lifecycle_status = live_application_status();
  if (lifecycle_status != ULTRA_QT_OK) {
    return lifecycle_status;
  }
  if (!is_live(root)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (root->terminal || tab_token == 0 || tab_generation == 0 ||
      utf8_title == nullptr || !can_mutate(root) ||
      has_tab_identity(root, tab_token, tab_generation)) {
    return !can_mutate(root) ? ULTRA_QT_CALLBACK_ACTIVE
                             : ULTRA_QT_INVALID_ARGUMENT;
  }

  try {
    std::unique_ptr<UltraQtTabHandle> handle(new UltraQtTabHandle{
        root, tab_token, tab_generation, QString::fromUtf8(utf8_title),
        nullptr, nullptr, 0});
    auto *raw_handle = handle.get();
    tab_tombstones.push_back(std::move(handle));

    std::unique_ptr<QWidget> page(new QWidget());
    raw_handle->page_instance_id = allocate_native_instance_id();
    if (raw_handle->page_instance_id == 0) {
      return ULTRA_QT_CREATE_FAILED;
    }
    raw_handle->page = page.get();
    auto root_insert = root->tabs.insert(raw_handle);
    if (!root_insert.second) {
      raw_handle->page = nullptr;
      return ULTRA_QT_CREATE_FAILED;
    }
    try {
      if (!live_tabs.insert(raw_handle).second) {
        root->tabs.erase(raw_handle);
        raw_handle->page = nullptr;
        return ULTRA_QT_CREATE_FAILED;
      }
    } catch (...) {
      root->tabs.erase(raw_handle);
      raw_handle->page = nullptr;
      throw;
    }
    page.release();
    *out_tab = raw_handle;
    return ULTRA_QT_OK;
  } catch (...) {
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus
ultra_qt_tab_destroy(UltraQtTabHandle **inout_tab) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (inout_tab == nullptr || !is_live(*inout_tab)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  auto *tab = *inout_tab;
  if (!can_mutate(tab->root)) {
    return ULTRA_QT_CALLBACK_ACTIVE;
  }
  if (tab->owner_window != nullptr) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  delete tab->page;
  tab->page = nullptr;
  tab->root->tabs.erase(tab);
  live_tabs.erase(tab);
  *inout_tab = nullptr;
  return ULTRA_QT_OK;
}

extern "C" UltraQtStatus ultra_qt_tab_set_title(
    UltraQtTabHandle *tab, const char *utf8_title) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(tab)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (utf8_title == nullptr) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  if (tab->root->terminal) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  if (!can_mutate(tab->root)) {
    return ULTRA_QT_CALLBACK_ACTIVE;
  }
  try {
    const QString title = QString::fromUtf8(utf8_title);
    if (tab->owner_window != nullptr) {
      auto *window = tab->owner_window;
      const int index = window->widget->indexOf(tab->page);
      if (index < 0) {
        return ULTRA_QT_INVALID_ARGUMENT;
      }
      SuppressionScope suppression(window);
      window->widget->setTabText(index, title);
    }
    tab->title = title;
    return ULTRA_QT_OK;
  } catch (...) {
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus ultra_qt_tab_window_insert(
    UltraQtTabWindowHandle *window, UltraQtTabHandle *tab,
    std::int32_t index) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(window) || !is_live(tab)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (window->root != tab->root || window->root->terminal ||
      window->retired ||
      tab->owner_window != nullptr || index < 0 ||
      index > window->widget->count()) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  if (!can_mutate(window->root)) {
    return ULTRA_QT_CALLBACK_ACTIVE;
  }
  try {
    tab->owner_window = window;
    SuppressionScope suppression(window);
    const int inserted = window->widget->insertTab(index, tab->page, tab->title);
    if (inserted < 0) {
      tab->owner_window = nullptr;
      return ULTRA_QT_CREATE_FAILED;
    }
    return ULTRA_QT_OK;
  } catch (...) {
    tab->owner_window = nullptr;
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus ultra_qt_tab_window_remove(
    UltraQtTabWindowHandle *window, UltraQtTabHandle *tab) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(window) || !is_live(tab)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (window->root != tab->root || tab->owner_window != window) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  if (!can_mutate(window->root)) {
    return ULTRA_QT_CALLBACK_ACTIVE;
  }
  const int index = window->widget->indexOf(tab->page);
  if (index < 0) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  try {
    SuppressionScope suppression(window);
    window->widget->removeTab(index);
    tab->page->hide();
    tab->page->setParent(nullptr);
    tab->owner_window = nullptr;
    return ULTRA_QT_OK;
  } catch (...) {
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus ultra_qt_tab_window_set_current_index(
    UltraQtTabWindowHandle *window, std::int32_t index) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(window)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (window->root->terminal || window->retired || index < -1 ||
      index >= window->widget->count()) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  if (!can_mutate(window->root)) {
    return ULTRA_QT_CALLBACK_ACTIVE;
  }
  try {
    SuppressionScope suppression(window);
    window->widget->setCurrentIndex(index);
    return ULTRA_QT_OK;
  } catch (...) {
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus ultra_qt_tab_window_move(
    UltraQtTabWindowHandle *window, std::int32_t from_index,
    std::int32_t to_index) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(window)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  const int count = window->widget->count();
  if (window->root->terminal || window->retired || from_index < 0 ||
      to_index < 0 ||
      from_index >= count || to_index >= count) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  if (!can_mutate(window->root)) {
    return ULTRA_QT_CALLBACK_ACTIVE;
  }
  try {
    SuppressionScope suppression(window);
    window->widget->tabBar()->moveTab(from_index, to_index);
    return ULTRA_QT_OK;
  } catch (...) {
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus ultra_qt_tab_is_attached(
    UltraQtTabHandle *tab, std::int32_t *out_is_attached) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(tab)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (out_is_attached == nullptr) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  *out_is_attached = tab->owner_window == nullptr ? 0 : 1;
  return ULTRA_QT_OK;
}

extern "C" UltraQtStatus ultra_qt_tab_page_instance_id(
    UltraQtTabHandle *tab, std::uint64_t *out_instance_id) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(tab)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (out_instance_id == nullptr) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  *out_instance_id = tab->page_instance_id;
  return ULTRA_QT_OK;
}

extern "C" UltraQtStatus ultra_qt_tab_root_callback_depth(
    UltraQtTabRootHandle *root, std::uint32_t *out_callback_depth) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(root)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (out_callback_depth == nullptr) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  *out_callback_depth = root->callback_depth;
  return ULTRA_QT_OK;
}

extern "C" UltraQtStatus ultra_qt_tab_window_select_for_testing(
    UltraQtTabWindowHandle *window, std::int32_t index) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(window)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (window->root->terminal || window->retired || index < 0 ||
      index >= window->widget->count()) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  if (!can_mutate(window->root)) {
    return ULTRA_QT_CALLBACK_ACTIVE;
  }
  try {
    // Deliberately omit SuppressionScope so the connected native signal path
    // observes this as a user selection.
    window->widget->setCurrentIndex(index);
    return ULTRA_QT_OK;
  } catch (...) {
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus ultra_qt_tab_window_move_for_testing(
    UltraQtTabWindowHandle *window, std::int32_t from_index,
    std::int32_t to_index) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(window)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  const int count = window->widget->count();
  if (window->root->terminal || window->retired || from_index < 0 ||
      to_index < 0 || from_index >= count || to_index >= count) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  if (!can_mutate(window->root)) {
    return ULTRA_QT_CALLBACK_ACTIVE;
  }
  try {
    // Deliberately omit SuppressionScope so tabMoved follows the native path.
    window->widget->tabBar()->moveTab(from_index, to_index);
    return ULTRA_QT_OK;
  } catch (...) {
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus ultra_qt_tab_window_close_tab_for_testing(
    UltraQtTabWindowHandle *window, std::int32_t index) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(window)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (window->root->terminal || window->retired || index < 0 ||
      index >= window->widget->count()) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  if (!can_mutate(window->root)) {
    return ULTRA_QT_CALLBACK_ACTIVE;
  }
  try {
    Q_EMIT window->widget->tabCloseRequested(index);
    return ULTRA_QT_OK;
  } catch (...) {
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus ultra_qt_tab_window_title_matches_for_testing(
    UltraQtTabWindowHandle *window, std::int32_t index,
    const char *expected_utf8_title, std::int32_t *out_matches) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(window)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (expected_utf8_title == nullptr || out_matches == nullptr || index < 0 ||
      index >= window->widget->count()) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  *out_matches = window->widget->tabText(index) ==
                         QString::fromUtf8(expected_utf8_title)
                     ? 1
                     : 0;
  return ULTRA_QT_OK;
}

extern "C" UltraQtStatus
ultra_qt_tab_window_activation_request_count_for_testing(
    UltraQtTabWindowHandle *window, std::uint64_t *out_count) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(window)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (out_count == nullptr) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  *out_count = window->activation_request_count;
  return ULTRA_QT_OK;
}

extern "C" UltraQtStatus ultra_qt_tab_window_activate_for_testing(
    UltraQtTabWindowHandle *window) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(window)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (window->root->terminal || window->retired ||
      !window->widget->isVisible()) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  if (!can_mutate(window->root)) {
    return ULTRA_QT_CALLBACK_ACTIVE;
  }
  try {
    QEvent event(QEvent::WindowActivate);
    QApplication::sendEvent(window->widget, &event);
    return ULTRA_QT_OK;
  } catch (...) {
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus ultra_qt_tab_drop_for_testing(
    UltraQtTabWindowHandle *source_window,
    UltraQtTabWindowHandle *destination_window, UltraQtTabHandle *tab,
    std::int32_t destination_index) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(source_window) || !is_live(destination_window) ||
      !is_live(tab)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  auto *root = source_window->root;
  if (root->terminal || destination_window->root->terminal ||
      source_window->retired || destination_window->retired ||
      tab->root != root || tab->owner_window != source_window ||
      !can_mutate(root) || !can_mutate(destination_window->root)) {
    return !can_mutate(root) || !can_mutate(destination_window->root)
               ? ULTRA_QT_CALLBACK_ACTIVE
               : ULTRA_QT_INVALID_ARGUMENT;
  }
  const int source_index = source_window->widget->indexOf(tab->page);
  auto *destination_bar = static_cast<UltraQtTabBar *>(
      destination_window->widget->tabBar());
  if (source_index < 0 || destination_index < 0 ||
      destination_index > destination_bar->count()) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }

  try {
    const UltraQtTabDragPayload payload{
        root->root_token,
        root->runtime_generation,
        tab->tab_token,
        tab->tab_generation,
        source_window->window_token,
        source_window->window_generation};
    const QByteArray encoded = encode_drag_payload(payload);
    if (encoded.isEmpty()) {
      return ULTRA_QT_CREATE_FAILED;
    }
    QMimeData mime_data;
    mime_data.setData(kUltraQtTabDragMimeType, encoded);

    QPoint position(0, 0);
    if (destination_index < destination_bar->count()) {
      const QRect rectangle = destination_bar->tabRect(destination_index);
      const int direction =
          destination_bar->layoutDirection() == Qt::RightToLeft ? 1 : -1;
      position.setX(rectangle.center().x() + direction);
      position.setY(rectangle.center().y());
    } else {
      position.setX(std::max(0, destination_bar->width() - 1));
      position.setY(std::max(0, destination_bar->height() / 2));
    }

    QDropEvent event(QPointF(position), Qt::MoveAction, &mime_data,
                     Qt::LeftButton, Qt::NoModifier);
    event.ignore();
    destination_bar->dropEventForTesting(&event);
    return event.isAccepted() ? ULTRA_QT_OK : ULTRA_QT_INVALID_ARGUMENT;
  } catch (...) {
    return ULTRA_QT_CREATE_FAILED;
  }
}

extern "C" UltraQtStatus ultra_qt_tab_tear_out_for_testing(
    UltraQtTabWindowHandle *source_window, UltraQtTabHandle *tab,
    std::uint32_t outside_release_facts) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  if (!is_live(source_window) || !is_live(tab)) {
    return ULTRA_QT_INVALID_HANDLE;
  }
  if (source_window->root->terminal || source_window->retired ||
      tab->root != source_window->root || tab->owner_window != source_window) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  if (!can_mutate(source_window->root)) {
    return ULTRA_QT_CALLBACK_ACTIVE;
  }

  constexpr std::uint32_t known_facts =
      ULTRA_QT_TEST_RELEASE_LEFT_NONSYNTHESIZED |
      ULTRA_QT_TEST_RELEASE_ESCAPE_SEEN |
      ULTRA_QT_TEST_RELEASE_ACTION_IGNORED |
      ULTRA_QT_TEST_RELEASE_HAS_DRAG_TARGET |
      ULTRA_QT_TEST_RELEASE_HAS_SCREEN |
      ULTRA_QT_TEST_RELEASE_HAS_WIDGET;
  if ((outside_release_facts & ~known_facts) != 0) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  const OutsideReleaseFacts facts{
      (outside_release_facts & ULTRA_QT_TEST_RELEASE_ACTION_IGNORED) != 0,
      (outside_release_facts & ULTRA_QT_TEST_RELEASE_HAS_DRAG_TARGET) != 0,
      (outside_release_facts & ULTRA_QT_TEST_RELEASE_LEFT_NONSYNTHESIZED) != 0,
      (outside_release_facts & ULTRA_QT_TEST_RELEASE_ESCAPE_SEEN) != 0,
      (outside_release_facts & ULTRA_QT_TEST_RELEASE_HAS_SCREEN) != 0,
      (outside_release_facts & ULTRA_QT_TEST_RELEASE_HAS_WIDGET) != 0};
  if (!is_positive_outside_release(facts)) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }

  const int source_index = source_window->widget->indexOf(tab->page);
  if (source_index < 0) {
    return ULTRA_QT_INVALID_ARGUMENT;
  }
  return emit_tab_event(source_window, kUltraQtTabEventTabTornOut, tab,
                        source_index, -1)
             ? ULTRA_QT_OK
             : ULTRA_QT_CREATE_FAILED;
}
