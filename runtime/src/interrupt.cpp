// SPDX-License-Identifier: MIT
// Snakehead runtime: interrupts (specification 4.6; interrupt.hpp): the slow path of a safe point,
// the host's poll callback and the stand-alone program's SIGINT handler.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <atomic>
#include <cerrno>
#include <csignal>
#include <cstdint>
#if !defined(_WIN32) && !defined(__EMSCRIPTEN__) && !defined(SNAKEHEAD_MCU)
#include <fcntl.h>
#include <unistd.h>
#endif
#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#endif
#if defined(_MSC_VER) && !defined(__clang__)
#include <intrin.h>   // _ReturnAddress
#endif
#if defined(__EMSCRIPTEN__)
#include <emscripten.h>
#endif
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/core.hpp"
#if defined(SNAKEHEAD_HOST_TRACE)
// trace.hpp's two this file calls (its header, through str.hpp, does not stand <windows.h>'s min)
namespace snakehead::host_trace {
void safepoint_seen();
void interrupted();
}
#endif
#endif

#if defined(__EMSCRIPTEN__)
// Under node: the process kills itself with SIGINT, which ends it at once while node has no
// listener for the signal (as a program of the native targets ends); nothing where it cannot (a
// browser, Windows, where node has no SIGINT to send).
EM_JS(void, snakehead_wasm_kill_sigint, (), {
    try {
        if (typeof process !== "undefined" && process.platform != "win32" && process.listenerCount("SIGINT") == 0)
            process.kill(process.pid, "SIGINT");
    } catch (e) {
    }
});
#endif

namespace snakehead {

namespace {

// The poll callback (interrupt.hpp): set while no script code runs, read at safe points.
std::atomic<interrupt_poll> interrupt_poll_fn{nullptr};
std::atomic<void*> interrupt_poll_data{nullptr};
std::atomic<std::uint32_t> interrupt_poll_every{1024};
// Safe points this thread passed since its last poll.
thread_local std::uint32_t interrupt_poll_count = 0;
// The thread that set the callback, by the address of its interrupt_poll_count (unique per live
// thread): the only one that polls.
std::atomic<const void*> interrupt_poll_thread{nullptr};
// Whether this thread takes requests (interrupt.hpp: all but a job's workers).
thread_local bool interrupt_taker = true;

// KeyboardInterrupt() with no args, as CPython's signal handler raises it, first raised at [at]:
// the safe point in the generated code that called safepoint_slow (the report of an uncaught one
// names its line, not this file's).
void raise_keyboard_interrupt([[maybe_unused]] void* at)
{
    KeyboardInterrupt* e = make<KeyboardInterrupt>();
#if defined(__EMSCRIPTEN__)
    e->raised_at = e;   // located, with no place (WebAssembly finds a frame by its own walk)
#else
    e->raised_at = at;   // raise() keeps a place already set
#endif
    raise(e);
}

}  // namespace

void set_takes_interrupts(bool takes) noexcept { interrupt_taker = takes; }
bool takes_interrupts() noexcept { return interrupt_taker; }

void set_interrupt_poll(interrupt_poll poll, void* data, std::uint32_t every)
{
    interrupt_poll_thread.store(&interrupt_poll_count, std::memory_order_relaxed);
    interrupt_poll_count = 0;
    interrupt_poll_data.store(data, std::memory_order_relaxed);
    interrupt_poll_every.store(every == 0 ? 1 : every, std::memory_order_relaxed);
    interrupt_poll_fn.store(poll, std::memory_order_release);
    if (poll != nullptr)
        detail::interrupt_state.fetch_or(detail::interrupt_poll_set, std::memory_order_release);
    else
        detail::interrupt_state.fetch_and(~detail::interrupt_poll_set, std::memory_order_release);
}

void set_stand_alone()
{
#if !defined(_WIN32) && !defined(__EMSCRIPTEN__) && !defined(SNAKEHEAD_MCU)
    std::signal(SIGPIPE, SIG_IGN);
    // Started with its output closed (prog >&-): what it prints goes nowhere, as in CPython, whose
    // sys.stdout is None then; and never into the file that would get the descriptor
    for (const int fd : {1, 2}) {
        if (fcntl(fd, F_GETFD) >= 0 || errno != EBADF)
            continue;
        const int nowhere = open("/dev/null", O_WRONLY);
        if (nowhere >= 0 && nowhere != fd) {
            static_cast<void>(dup2(nowhere, fd));
            close(nowhere);
        }
    }
#endif
    detail::output_errors_raise.store(true, std::memory_order_relaxed);
}

bool detail::safepoint_slow()
{
#if defined(_MSC_VER) && !defined(__clang__)
    void* const at = _ReturnAddress();
#elif defined(__EMSCRIPTEN__)
    void* const at = nullptr;
#else
    void* const at = __builtin_return_address(0);
#endif
#if defined(SNAKEHEAD_HOST_TRACE)
    host_trace::safepoint_seen();
#endif
    const std::uint32_t state = interrupt_state.load(std::memory_order_acquire);
    // the request is taken by one safe point of a thread that takes them: the first to clear the
    // bit raises
    if ((state & interrupt_requested) != 0 && interrupt_taker
        && (interrupt_state.fetch_and(~interrupt_requested, std::memory_order_acq_rel) & interrupt_requested) != 0) {
#if defined(SNAKEHEAD_HOST_TRACE)
        host_trace::interrupted();
#endif
        raise_keyboard_interrupt(at);
        return false;
    }
#if !defined(SNAKEHEAD_OUTPUT_CANNOT_FAIL)
    if ((state & interrupt_output) != 0 && interrupt_taker) {
        if (const int code = take_output_error(1); code != 0) {
            BaseException* e = system_error(code);
#if defined(__EMSCRIPTEN__)
            e->raised_at = e;
#else
            e->raised_at = at;
#endif
            raise(e);
            return false;
        }
    }
#endif
    if ((state & interrupt_poll_set) != 0 && interrupt_poll_thread.load(std::memory_order_relaxed) == &interrupt_poll_count
        && ++interrupt_poll_count >= interrupt_poll_every.load(std::memory_order_relaxed)) {
        interrupt_poll_count = 0;
        const interrupt_poll poll = interrupt_poll_fn.load(std::memory_order_acquire);
#if defined(SNAKEHEAD_THREADS)
        in_poll = true;   // (begin_sharing)
        const bool asked = poll != nullptr && poll(interrupt_poll_data.load(std::memory_order_relaxed));
        in_poll = false;
#else
        const bool asked = poll != nullptr && poll(interrupt_poll_data.load(std::memory_order_relaxed));
#endif
        if (asked) {
#if defined(SNAKEHEAD_HOST_TRACE)
            host_trace::interrupted();
#endif
            raise_keyboard_interrupt(at);
            return false;
        }
    }
    return true;
}

#if defined(__EMSCRIPTEN__) || defined(SNAKEHEAD_MCU)   // (no signals: no Ctrl+C to catch)
void catch_sigint() {}
#elif defined(_WIN32)
namespace {
BOOL WINAPI on_console_ctrl(DWORD event)
{
    if (event != CTRL_C_EVENT)
        return FALSE;   // Ctrl+Break, closing the console: the default (the process ends)
    // a second Ctrl+C while the first still waits for a safe point: the default (the process ends)
    const std::uint32_t before = detail::interrupt_state.fetch_or(detail::interrupt_requested, std::memory_order_relaxed);
    return (before & detail::interrupt_requested) != 0 ? FALSE : TRUE;
}
}  // namespace
void catch_sigint() { SetConsoleCtrlHandler(on_console_ctrl, TRUE); }
#else
namespace {
// A request; a second SIGINT while the first still waits for a safe point (the program is
// blocked: input(), a C function, a wait, a deadlock) ends the process by SIGINT's
// default action. Only async-signal-safe calls.
void on_sigint(int)
{
    const std::uint32_t before = detail::interrupt_state.fetch_or(detail::interrupt_requested, std::memory_order_relaxed);
    if ((before & detail::interrupt_requested) != 0) {
        std::signal(SIGINT, SIG_DFL);
        std::raise(SIGINT);
    }
}
}  // namespace
void catch_sigint()
{
    struct sigaction action = {};
    action.sa_handler = on_sigint;
    sigemptyset(&action.sa_mask);
    // a system call the signal interrupts is restarted: the request waits for the next safe point
    action.sa_flags = SA_RESTART;
    sigaction(SIGINT, &action, nullptr);
}
#endif

// How a stand-alone program ends after an uncaught KeyboardInterrupt, as CPython ends: killed by
// SIGINT, with its default action (so that a shell sees an interrupted program); on Windows the
// status STATUS_CONTROL_C_EXIT. Called after the report and the closes.
int detail::interrupted_exit()
{
#if defined(__EMSCRIPTEN__)
    snakehead_wasm_kill_sigint();
    return 130;   // (it could not: 128 + 2)
#elif defined(SNAKEHEAD_MCU)
    return 130;
#elif defined(_WIN32)
    return static_cast<int>(0xC000013AL);
#else
    std::signal(SIGINT, SIG_DFL);
    std::raise(SIGINT);
    return 130;   // (SIGINT blocked or ignored by the parent: 128 + 2)
#endif
}

}  // namespace snakehead
