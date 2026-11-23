#ifndef ULTRA_QT_RUNTIME_BRIDGE_H
#define ULTRA_QT_RUNTIME_BRIDGE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct UltraQtWidgetHandle UltraQtWidgetHandle;
typedef int32_t UltraQtStatus;

enum {
  ULTRA_QT_OK = 0,
  ULTRA_QT_ALREADY_CREATED = 1,
  ULTRA_QT_FOREIGN_APPLICATION_PRESENT = 2,
  ULTRA_QT_ALREADY_DESTROYED = 3,
  ULTRA_QT_NO_APPLICATION = 4,
  ULTRA_QT_WIDGETS_LIVE = 5,
  ULTRA_QT_WRONG_THREAD = 6,
  ULTRA_QT_INVALID_HANDLE = 7,
  ULTRA_QT_CREATE_FAILED = 8,
  ULTRA_QT_INVALID_ARGUMENT = 9
};

UltraQtStatus ultra_qt_app_create(void);
UltraQtStatus ultra_qt_app_destroy(void);
UltraQtStatus ultra_qt_app_exec(int32_t *out_exit_code);
UltraQtStatus ultra_qt_app_request_quit(void);
UltraQtStatus ultra_qt_widget_create(UltraQtWidgetHandle **out_handle);
UltraQtStatus ultra_qt_widget_destroy(UltraQtWidgetHandle **inout_handle);
UltraQtStatus ultra_qt_widget_show(UltraQtWidgetHandle *handle);
UltraQtStatus ultra_qt_widget_set_window_title(
    UltraQtWidgetHandle *handle,
    const char *utf8_title
);
UltraQtStatus ultra_qt_widget_resize(
    UltraQtWidgetHandle *handle,
    int32_t width,
    int32_t height
);

#ifdef __cplusplus
}
#endif

#endif
