#include "QtRuntimeBridge.h"

#include <QApplication>
#include <QByteArray>
#include <QCoreApplication>
#include <QGuiApplication>
#include <QMetaObject>
#include <QString>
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
#include <unordered_set>
#include <vector>

struct UltraQtWidgetHandle {
  QWidget *widget;
};

namespace {

enum class AppState { never_created, live, destroyed };

AppState state = AppState::never_created;
QApplication *application = nullptr;
std::mutex application_mutex;
int app_argc = 1;
char app_name[] = "Ultra Qt Runtime";
char *app_argv[] = {app_name, nullptr};
std::vector<std::unique_ptr<UltraQtWidgetHandle>> handle_tombstones;
std::unordered_set<UltraQtWidgetHandle *> live_handles;
std::uint64_t app_creations = 0;
std::uint64_t app_destructions = 0;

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
    if (!live_handles.empty() || !QApplication::allWidgets().isEmpty()) {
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
          QCoreApplication::quit();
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
