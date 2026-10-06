#ifndef ULTRA_WIN_BRIDGE_H
#define ULTRA_WIN_BRIDGE_H

#include <stdint.h>

#if defined(_WIN32)
#define ULTRAWIN_CALL __cdecl
#if defined(ULTRAWIN_BRIDGE_BUILD)
#define ULTRAWIN_API __declspec(dllexport)
#else
#define ULTRAWIN_API __declspec(dllimport)
#endif
#else
#define ULTRAWIN_CALL
#define ULTRAWIN_API
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef struct UltraWinBridgeHandleOpaque* UltraWinBridgeHandle;
typedef uint32_t UltraWinStatus;

enum {
    ULTRAWIN_STATUS_SUCCESS = 0u,
    ULTRAWIN_STATUS_INVALID_ARGUMENT = 1u,
    ULTRAWIN_STATUS_ABI_MISMATCH = 2u,
    ULTRAWIN_STATUS_RUNTIME_ABSENT = 3u,
    ULTRAWIN_STATUS_BOOTSTRAP_FAILURE = 4u,
    ULTRAWIN_STATUS_NATIVE_FAILURE = 5u,
    ULTRAWIN_STATUS_BUFFER_TOO_SMALL = 6u
};

#define ULTRAWIN_BRIDGE_ABI_V1 1u

/*
 * Canary handles are created and destroyed by this bridge. The caller must
 * release each successfully created handle exactly once with
 * UltraWinBridgeCanaryRelease. Calls in ABI v1 are serialized by the caller.
 * The bridge owns the private Windows App SDK bootstrap lifetime until release.
 */
ULTRAWIN_API uint32_t ULTRAWIN_CALL UltraWinBridgeABIVersion(void);

/*
 * The caller must initialize COM on this thread before Create and keep it
 * initialized through Inspect and Release. ABI v1 calls are serialized.
 */
ULTRAWIN_API UltraWinStatus ULTRAWIN_CALL UltraWinBridgeCanaryCreate(
    uint32_t expected_abi_version,
    UltraWinBridgeHandle* out_handle);

/*
 * Returns the UTF-8 WinUI metadata identity, including its trailing NUL.
 * Query with buffer == NULL and capacity == 0; BUFFER_TOO_SMALL reports the
 * required byte count. Then call again with a buffer of at least that size.
 */
ULTRAWIN_API UltraWinStatus ULTRAWIN_CALL UltraWinBridgeCanaryInspect(
    UltraWinBridgeHandle handle,
    char* buffer,
    uint32_t capacity,
    uint32_t* out_required_bytes);

/* Consumes and nulls *inout_handle even if native shutdown reports failure. */
ULTRAWIN_API UltraWinStatus ULTRAWIN_CALL UltraWinBridgeCanaryRelease(
    UltraWinBridgeHandle* inout_handle);

#ifdef __cplusplus
}
#endif

#endif /* ULTRA_WIN_BRIDGE_H */
