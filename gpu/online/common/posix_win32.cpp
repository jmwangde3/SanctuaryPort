// SPDX-License-Identifier: GPL-2.0-or-later
// bbport (Windows): the thread-naming helper common/thread.cpp expects from posix_win32.cpp.
#ifdef _WIN32
#include <windows.h>

extern "C" void bb_win32_set_thread_name(const char* name) {
    using SetThreadDescriptionFn = HRESULT(WINAPI*)(HANDLE, PCWSTR);
    static const SetThreadDescriptionFn set_description = [] {
        HMODULE kernel = GetModuleHandleW(L"kernel32.dll");
        return kernel ? reinterpret_cast<SetThreadDescriptionFn>(
                            GetProcAddress(kernel, "SetThreadDescription"))
                      : nullptr;
    }();
    if (!set_description || !name) return;
    wchar_t wide[64] = {};
    int i = 0;
    for (; name[i] && i < 63; ++i) wide[i] = static_cast<wchar_t>(name[i]);
    set_description(GetCurrentThread(), wide);
}
#endif
