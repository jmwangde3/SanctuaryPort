// SPDX-FileCopyrightText: Copyright 2026 bbport contributors
// SPDX-License-Identifier: GPL-2.0-or-later
// bbport: GPU-side check failures stop the port with exit code 23.
#include <cstdio>
#include <cstdlib>
#include <stdexcept>
#include <chrono>
#include <thread>
#include "common/assert.h"
#include "common/logging/log.h"
#if defined(__has_include) && __has_include(<execinfo.h>)
#include <execinfo.h>
#define BB_HAVE_BACKTRACE 1
#else
#define BB_HAVE_BACKTRACE 0
#endif
#include <unistd.h>

// bb-probe (probe.c): set while the port restarts itself through run.sh. The device fd is closed
// before exec; Vulkan calls failing then are not errors: this thread waits for the exec instead.
extern "C" __attribute__((weak)) volatile int runtime_restarting; // absent in the tests

bool g_bb_assert_throws = false;

void assert_fail_impl() {
    if (g_bb_assert_throws) {
        throw std::runtime_error("assertion failed");
    }
    if (&runtime_restarting && runtime_restarting) {
#ifdef _WIN32
        for (;;) {
            std::this_thread::sleep_for(std::chrono::hours(1));
        }
#else
        for (;;) {
            pause();
        }
#endif
    }
    std::fflush(stdout);
    // The calls that led here (module+offset: addr2line -e out/gpu/libbbgpu.so).
#if BB_HAVE_BACKTRACE
    void* frames[48];
    const int depth = backtrace(frames, 48);
    std::fputs("Assertion call stack:\n", stderr);
    backtrace_symbols_fd(frames, depth, STDERR_FILENO);
#endif
    std::fputs("STOP: GPU library assertion failed (see GPU log above)\n", stderr);
    std::_Exit(23);
}

[[noreturn]] void unreachable_impl() {
    assert_fail_impl();
    throw std::runtime_error("Unreachable code");
}

void assert_fail_debug_msg(const char* msg) {
    LOG_CRITICAL(Debug, "Assertion Failed!\n{}", msg);
    assert_fail_impl();
}
