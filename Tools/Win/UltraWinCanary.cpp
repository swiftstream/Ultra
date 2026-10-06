#include "../../Sources/WinRuntimeBridge/UltraWinBridge.h"

#include <Windows.h>
#include <objbase.h>

#include <cwctype>
#include <cstring>
#include <iomanip>
#include <iostream>
#include <string>

namespace {

using AbiVersionFn = uint32_t(ULTRAWIN_CALL*)();
using CanaryCreateFn = UltraWinStatus(ULTRAWIN_CALL*)(
    uint32_t, UltraWinBridgeHandle*);
using CanaryInspectFn = UltraWinStatus(ULTRAWIN_CALL*)(
    UltraWinBridgeHandle, char*, uint32_t, uint32_t*);
using CanaryReleaseFn = UltraWinStatus(ULTRAWIN_CALL*)(UltraWinBridgeHandle*);

constexpr char kExpectedWinUiIdentity[] = "Microsoft.UI.Xaml.Controls.Button";

class ComApartment final {
public:
    ComApartment() = default;
    ComApartment(const ComApartment&) = delete;
    ComApartment& operator=(const ComApartment&) = delete;

    ~ComApartment() {
        CoUninitialize();
    }
};

const wchar_t* status_name(UltraWinStatus status) noexcept {
    switch (status) {
    case ULTRAWIN_STATUS_SUCCESS: return L"success";
    case ULTRAWIN_STATUS_INVALID_ARGUMENT: return L"invalid argument";
    case ULTRAWIN_STATUS_ABI_MISMATCH: return L"ABI mismatch";
    case ULTRAWIN_STATUS_RUNTIME_ABSENT: return L"Windows App SDK runtime absent";
    case ULTRAWIN_STATUS_BOOTSTRAP_FAILURE: return L"Windows App SDK bootstrap failure";
    case ULTRAWIN_STATUS_NATIVE_FAILURE: return L"native canary failure";
    case ULTRAWIN_STATUS_BUFFER_TOO_SMALL: return L"inspection buffer too small";
    default: return L"unknown bridge status";
    }
}

bool is_absolute_windows_path(const std::wstring& path) noexcept {
    if (path.size() >= 3 && std::iswalpha(path[0]) && path[1] == L':' &&
        (path[2] == L'\\' || path[2] == L'/')) {
        return true;
    }

    if (path.size() < 5 ||
        !((path[0] == L'\\' && path[1] == L'\\') ||
          (path[0] == L'/' && path[1] == L'/'))) {
        return false;
    }

    const size_t server_end = path.find_first_of(L"\\/", 2);
    return server_end != std::wstring::npos && server_end > 2 &&
           server_end + 1 < path.size() &&
           path.find_first_of(L"\\/", server_end + 1) != server_end + 1;
}

template <typename Function>
Function load_export(HMODULE module, const char* name) noexcept {
    return reinterpret_cast<Function>(GetProcAddress(module, name));
}

int fail(const wchar_t* diagnostic) {
    std::wcerr << L"UltraWinCanary: " << diagnostic << L'\n';
    return 1;
}

} // namespace

int wmain(int argc, wchar_t** argv) {
    if (argc != 2 || argv[1] == nullptr || argv[1][0] == L'\0') {
        return fail(L"missing validated absolute bridge DLL path");
    }

    const std::wstring dll_path(argv[1]);
    if (!is_absolute_windows_path(dll_path)) {
        return fail(L"bridge DLL path must be absolute; PATH/current-directory lookup is forbidden");
    }

    const HRESULT com_result = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    if (FAILED(com_result)) {
        std::wcerr << L"UltraWinCanary: CoInitializeEx failed with HRESULT 0x"
                   << std::uppercase << std::hex
                   << static_cast<unsigned long>(com_result) << std::dec << L'\n';
        return 1;
    }
    const ComApartment com_apartment;

    HMODULE module = LoadLibraryW(dll_path.c_str());
    if (module == nullptr) {
        return fail(L"LoadLibraryW failed for the supplied absolute bridge path");
    }

    const auto abi_version = load_export<AbiVersionFn>(module, "UltraWinBridgeABIVersion");
    const auto create = load_export<CanaryCreateFn>(module, "UltraWinBridgeCanaryCreate");
    const auto inspect = load_export<CanaryInspectFn>(module, "UltraWinBridgeCanaryInspect");
    const auto release = load_export<CanaryReleaseFn>(module, "UltraWinBridgeCanaryRelease");
    if (abi_version == nullptr || create == nullptr || inspect == nullptr || release == nullptr) {
        FreeLibrary(module);
        return fail(L"required undecorated bridge export is missing");
    }
    if (abi_version() != ULTRAWIN_BRIDGE_ABI_V1) {
        FreeLibrary(module);
        return fail(L"bridge reports the wrong ABI version");
    }

    UltraWinBridgeHandle handle = nullptr;
    UltraWinStatus status = create(ULTRAWIN_BRIDGE_ABI_V1, &handle);
    if (status != ULTRAWIN_STATUS_SUCCESS || handle == nullptr) {
        FreeLibrary(module);
        std::wcerr << L"UltraWinCanary: canary create failed: " << status_name(status) << L'\n';
        return 1;
    }

    uint32_t required_bytes = 0u;
    status = inspect(handle, nullptr, 0u, &required_bytes);
    char identity[128] = {};
    bool inspect_ok = status == ULTRAWIN_STATUS_BUFFER_TOO_SMALL &&
                      required_bytes > 1u && required_bytes <= sizeof(identity);
    bool identity_matches = false;
    if (inspect_ok) {
        status = inspect(handle, identity, static_cast<uint32_t>(sizeof(identity)),
                         &required_bytes);
        inspect_ok = status == ULTRAWIN_STATUS_SUCCESS;
        identity_matches = inspect_ok && std::strcmp(identity, kExpectedWinUiIdentity) == 0;
    }

    const UltraWinStatus release_status = release(&handle);
    const bool released_once = handle == nullptr;
    FreeLibrary(module);

    if (!inspect_ok) {
        std::wcerr << L"UltraWinCanary: WinUI identity inspection failed: "
                   << status_name(status) << L'\n';
        return 1;
    }
    if (!identity_matches) {
        return fail(L"projected WinUI metadata identity did not match the expected Button type");
    }
    if (release_status != ULTRAWIN_STATUS_SUCCESS || !released_once) {
        std::wcerr << L"UltraWinCanary: bridge handle release failed: "
                   << status_name(release_status) << L'\n';
        return 1;
    }

    std::wcout << L"UltraWinCanary: ABI v1; WinUI metadata identity verified; handle released once\n";
    return 0;
}
