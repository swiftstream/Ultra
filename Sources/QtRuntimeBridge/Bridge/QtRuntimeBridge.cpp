#include "QtRuntimeBridge.h"

#include <QApplication>
#include <QCoreApplication>
#include <QWidget>

#include <sys/syscall.h>
#include <sys/types.h>
#include <unistd.h>

#include <cstdint>
#include <cstdio>
#include <memory>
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
int app_argc = 1;
char app_name[] = "UIKitUltra Qt Runtime";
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

void emit_marker(const char *name) noexcept {
  const auto *instance = QCoreApplication::instance();
  const auto widget_count = application ? QApplication::allWidgets().size() : 0;
  std::fprintf(stderr,
               "ULTRA_QT_MARKER %s app_creations=%llu app_destructions=%llu "
               "live_handles=%zu qt_widgets=%lld qcore_instance=%s\n",
               name,
               static_cast<unsigned long long>(app_creations),
               static_cast<unsigned long long>(app_destructions),
               live_handles.size(), static_cast<long long>(widget_count),
               instance ? "present" : "null");
  std::fflush(stderr);
}

} // namespace

extern "C" UltraQtStatus ultra_qt_app_create(void) {
  if (!is_process_entry_thread()) {
    return ULTRA_QT_WRONG_THREAD;
  }
  try {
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
