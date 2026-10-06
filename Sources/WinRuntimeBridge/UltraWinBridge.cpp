#define ULTRAWIN_BRIDGE_BUILD
#define NOMINMAX
#include "UltraWinBridge.h"

#include <Windows.h>
#include <MddBootstrap.h>
#include <WindowsAppSDK-VersionInfo.h>
#include <winrt/base.h>
#include <winrt/Microsoft.UI.Xaml.Controls.h>

#include <limits>
#include <memory>

struct UltraWinBridgeHandleOpaque {
    bool bootstrap_initialized = false;
};

namespace {

constexpr uint32_t kWindowsAppSdkMajorMinor = WINDOWSAPPSDK_RELEASE_MAJORMINOR;
constexpr PACKAGE_VERSION kWindowsAppSdkMinimumVersion{
    WINDOWSAPPSDK_RUNTIME_VERSION_UINT64};

bool is_runtime_absent(HRESULT result) noexcept {
    return result == HRESULT_FROM_WIN32(ERROR_NOT_FOUND) ||
           result == HRESULT_FROM_WIN32(ERROR_MOD_NOT_FOUND) ||
           result == REGDB_E_CLASSNOTREG;
}

UltraWinStatus bootstrap_status(HRESULT result) noexcept {
    return is_runtime_absent(result) ? ULTRAWIN_STATUS_RUNTIME_ABSENT
                                     : ULTRAWIN_STATUS_BOOTSTRAP_FAILURE;
}

} // namespace

extern "C" ULTRAWIN_API uint32_t ULTRAWIN_CALL UltraWinBridgeABIVersion(void) {
    return ULTRAWIN_BRIDGE_ABI_V1;
}

extern "C" ULTRAWIN_API UltraWinStatus ULTRAWIN_CALL UltraWinBridgeCanaryCreate(
    uint32_t expected_abi_version,
    UltraWinBridgeHandle* out_handle) {
    if (out_handle == nullptr) {
        return ULTRAWIN_STATUS_INVALID_ARGUMENT;
    }
    *out_handle = nullptr;

    if (expected_abi_version != ULTRAWIN_BRIDGE_ABI_V1) {
        return ULTRAWIN_STATUS_ABI_MISMATCH;
    }

    try {
        auto handle = std::make_unique<UltraWinBridgeHandleOpaque>();
        const HRESULT result = MddBootstrapInitialize(
            kWindowsAppSdkMajorMinor, WINDOWSAPPSDK_RELEASE_VERSION_TAG_W,
            kWindowsAppSdkMinimumVersion);
        if (FAILED(result)) {
            return bootstrap_status(result);
        }

        handle->bootstrap_initialized = true;
        *out_handle = handle.release();
        return ULTRAWIN_STATUS_SUCCESS;
    } catch (...) {
        return ULTRAWIN_STATUS_NATIVE_FAILURE;
    }
}

extern "C" ULTRAWIN_API UltraWinStatus ULTRAWIN_CALL UltraWinBridgeCanaryInspect(
    UltraWinBridgeHandle handle,
    char* buffer,
    uint32_t capacity,
    uint32_t* out_required_bytes) {
    if (out_required_bytes == nullptr) {
        return ULTRAWIN_STATUS_INVALID_ARGUMENT;
    }
    *out_required_bytes = 0u;
    if (buffer != nullptr && capacity > 0u) {
        buffer[0] = '\0';
    }
    if (handle == nullptr || ((buffer == nullptr) != (capacity == 0u))) {
        return ULTRAWIN_STATUS_INVALID_ARGUMENT;
    }

    try {
        const auto identity =
            winrt::name_of<winrt::Microsoft::UI::Xaml::Controls::Button>();
        const int32_t wide_length = static_cast<int32_t>(identity.size());
        const int32_t byte_count = WideCharToMultiByte(
            CP_UTF8, WC_ERR_INVALID_CHARS, identity.data(), wide_length,
            nullptr, 0, nullptr, nullptr);
        if (byte_count <= 0 ||
            static_cast<uint64_t>(byte_count) + 1u >
                std::numeric_limits<uint32_t>::max()) {
            return ULTRAWIN_STATUS_NATIVE_FAILURE;
        }

        const uint32_t required = static_cast<uint32_t>(byte_count) + 1u;
        *out_required_bytes = required;
        if (buffer == nullptr || capacity < required) {
            if (buffer != nullptr && capacity > 0u) {
                buffer[0] = '\0';
            }
            return ULTRAWIN_STATUS_BUFFER_TOO_SMALL;
        }

        const int32_t written = WideCharToMultiByte(
            CP_UTF8, WC_ERR_INVALID_CHARS, identity.data(), wide_length,
            buffer, byte_count, nullptr, nullptr);
        if (written != byte_count) {
            *out_required_bytes = 0u;
            buffer[0] = '\0';
            return ULTRAWIN_STATUS_NATIVE_FAILURE;
        }
        buffer[byte_count] = '\0';
        return ULTRAWIN_STATUS_SUCCESS;
    } catch (...) {
        if (buffer != nullptr && capacity > 0u) {
            buffer[0] = '\0';
        }
        return ULTRAWIN_STATUS_NATIVE_FAILURE;
    }
}

extern "C" ULTRAWIN_API UltraWinStatus ULTRAWIN_CALL UltraWinBridgeCanaryRelease(
    UltraWinBridgeHandle* inout_handle) {
    if (inout_handle == nullptr || *inout_handle == nullptr) {
        return ULTRAWIN_STATUS_INVALID_ARGUMENT;
    }

    try {
        std::unique_ptr<UltraWinBridgeHandleOpaque> handle(*inout_handle);
        *inout_handle = nullptr;
        if (handle->bootstrap_initialized) {
            MddBootstrapShutdown();
            handle->bootstrap_initialized = false;
        }
        return ULTRAWIN_STATUS_SUCCESS;
    } catch (...) {
        *inout_handle = nullptr;
        return ULTRAWIN_STATUS_NATIVE_FAILURE;
    }
}
