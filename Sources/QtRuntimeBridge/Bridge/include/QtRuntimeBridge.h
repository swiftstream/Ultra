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
  ULTRA_QT_CREATE_FAILED = 8
};

UltraQtStatus ultra_qt_app_create(void);
UltraQtStatus ultra_qt_app_destroy(void);
UltraQtStatus ultra_qt_widget_create(UltraQtWidgetHandle **out_handle);
UltraQtStatus ultra_qt_widget_destroy(UltraQtWidgetHandle **inout_handle);

#ifdef __cplusplus
}
#endif

#endif
