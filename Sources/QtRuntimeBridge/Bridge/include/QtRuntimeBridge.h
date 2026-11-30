#ifndef ULTRA_QT_RUNTIME_BRIDGE_H
#define ULTRA_QT_RUNTIME_BRIDGE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct UltraQtWidgetHandle UltraQtWidgetHandle;
typedef struct UltraQtTabRootHandle UltraQtTabRootHandle;
typedef struct UltraQtTabWindowHandle UltraQtTabWindowHandle;
typedef struct UltraQtTabHandle UltraQtTabHandle;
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
  ULTRA_QT_INVALID_ARGUMENT = 9,
  ULTRA_QT_CALLBACK_ACTIVE = 10
};

enum {
  ULTRA_QT_TAB_EVENT_CURRENT_CHANGED = 1,
  ULTRA_QT_TAB_EVENT_MOVED = 2,
  ULTRA_QT_TAB_EVENT_CLOSE_REQUESTED = 3,
  ULTRA_QT_TAB_EVENT_WINDOW_CLOSE_REQUESTED = 4
};

typedef struct UltraQtTabEvent {
  int32_t kind;
  uint64_t event_sequence;
  uint64_t root_token;
  uint64_t runtime_generation;
  uint64_t window_token;
  uint64_t window_generation;
  uint64_t tab_token;
  uint64_t tab_generation;
  int32_t from_index;
  int32_t to_index;
} UltraQtTabEvent;

typedef void (*UltraQtTabEventCallback)(
    uint64_t context_token,
    const UltraQtTabEvent *event
);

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

UltraQtStatus ultra_qt_tab_root_create(
    uint64_t root_token,
    uint64_t runtime_generation,
    uint64_t callback_context_token,
    UltraQtTabEventCallback callback,
    UltraQtTabRootHandle **out_root
);
UltraQtStatus ultra_qt_tab_root_begin_teardown(UltraQtTabRootHandle *root);
UltraQtStatus ultra_qt_tab_root_destroy(UltraQtTabRootHandle **inout_root);

UltraQtStatus ultra_qt_tab_window_create(
    UltraQtTabRootHandle *root,
    uint64_t window_token,
    uint64_t window_generation,
    UltraQtTabWindowHandle **out_window
);
UltraQtStatus ultra_qt_tab_window_destroy(
    UltraQtTabWindowHandle **inout_window
);
UltraQtStatus ultra_qt_tab_window_show(UltraQtTabWindowHandle *window);
UltraQtStatus ultra_qt_tab_window_request_close(
    UltraQtTabWindowHandle *window
);
UltraQtStatus ultra_qt_tab_window_cancel_pending_close(
    UltraQtTabWindowHandle *window
);
UltraQtStatus ultra_qt_tab_window_retire(UltraQtTabWindowHandle *window);
UltraQtStatus ultra_qt_tab_window_tab_count(
    UltraQtTabWindowHandle *window,
    int32_t *out_count
);
UltraQtStatus ultra_qt_tab_window_current_index(
    UltraQtTabWindowHandle *window,
    int32_t *out_index
);
UltraQtStatus ultra_qt_tab_window_is_visible(
    UltraQtTabWindowHandle *window,
    int32_t *out_is_visible
);
UltraQtStatus ultra_qt_tab_window_has_pending_close(
    UltraQtTabWindowHandle *window,
    int32_t *out_has_pending_close
);
UltraQtStatus ultra_qt_tab_window_native_instance_id(
    UltraQtTabWindowHandle *window,
    uint64_t *out_instance_id
);

UltraQtStatus ultra_qt_tab_create(
    UltraQtTabRootHandle *root,
    uint64_t tab_token,
    uint64_t tab_generation,
    const char *utf8_title,
    UltraQtTabHandle **out_tab
);
UltraQtStatus ultra_qt_tab_destroy(UltraQtTabHandle **inout_tab);
UltraQtStatus ultra_qt_tab_set_title(
    UltraQtTabHandle *tab,
    const char *utf8_title
);
UltraQtStatus ultra_qt_tab_window_insert(
    UltraQtTabWindowHandle *window,
    UltraQtTabHandle *tab,
    int32_t index
);
UltraQtStatus ultra_qt_tab_window_remove(
    UltraQtTabWindowHandle *window,
    UltraQtTabHandle *tab
);
UltraQtStatus ultra_qt_tab_window_set_current_index(
    UltraQtTabWindowHandle *window,
    int32_t index
);
UltraQtStatus ultra_qt_tab_window_move(
    UltraQtTabWindowHandle *window,
    int32_t from_index,
    int32_t to_index
);
UltraQtStatus ultra_qt_tab_is_attached(
    UltraQtTabHandle *tab,
    int32_t *out_is_attached
);
UltraQtStatus ultra_qt_tab_page_instance_id(
    UltraQtTabHandle *tab,
    uint64_t *out_instance_id
);
UltraQtStatus ultra_qt_tab_root_callback_depth(
    UltraQtTabRootHandle *root,
    uint32_t *out_callback_depth
);

#ifdef __cplusplus
}
#endif

#endif
