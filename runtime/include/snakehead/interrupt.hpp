// SPDX-License-Identifier: MIT
// Snakehead runtime, interrupts (specification 4.6, C8): KeyboardInterrupt raised at the
// next safe point of the running script: a loop's back edge (once per block of steps in a
// strip-mined range loop) or the entry of a function on a cycle of calls. Included by core.hpp
// right after errors.hpp, not on its own.
//
// - snakehead::request_interrupt() sets the flag. It may be called from any thread and from a
//   signal handler (one lock-free atomic operation): the second entry of the runtime that may,
//   beside releasing a handle (5.2 I4). The next safe point on a thread that takes interrupts
//   clears it and raises KeyboardInterrupt there; a request made while no script code runs is
//   delivered at the first safe point of the next host entry. Each request raises once.
// - Which threads take it: as CPython delivers a signal to its main thread only, every thread
//   but a job's worker and a threading.Thread's (set_takes_interrupts(false) in both): the thread
//   of run_main, or a host's threads that enter script code. A worker passes its safe points
//   with the request left for the main thread (the slow path, while it waits). So a job that
//   loops while the main thread waits in its result() is not interrupted by the first Ctrl+C;
//   the second ends the process (below).
// - A stand-alone program (run_main) installs a handler of SIGINT (Ctrl+C; on Windows the
//   console's Ctrl+C event) that calls request_interrupt(), or, when a request is still waiting
//   (the second Ctrl+C before a safe point took the first: the program is blocked in input(), a
//   sleep, a C function, a wait or a deadlock), ends the process as SIGINT's default action does.
//   WebAssembly has no signal: there request_interrupt() is the only way in.
// - snakehead::set_interrupt_poll(): a host's poll callback (see there).
// - A safe point costs one relaxed atomic load and a branch predicted not taken
//   (snakehead::safepoint()); everything else is out of line.
// - Generated code reaches these through the macros of check.hpp (SNK_ENTER_POLL, SNK_POLLED),
//   which a shipping build under a host (SNAKEHEAD_NO_INTERRUPT_CHECKS) turns into the depth
//   count alone and `true`: the runtime itself is the same in every kind of build.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <atomic>
#include <cstdint>
#endif

SNAKEHEAD_EXPORT namespace snakehead {

namespace detail {

// The interrupt state, shared by every thread: 0 while there is nothing to do, which is all a
// safe point tests. Bits: a request is waiting; a poll callback is set; a write to the standard output
// failed (print() returns nothing, so its OSError is raised at the next safe point: text.cpp).
// Also, in a program with threads: the shared heap's collector asks every thread to stop at its
// next stopping point (interrupt_stop), or for the mark of its own region of one that may be in a
// loop that allocates nothing (interrupt_mark; threads.hpp); or one thread waits until each other one was at a
// safe point (interrupt_pass: threading::wait_for_readers). On the register VM a thread waits for its turn (interrupt_turn:
// runtime/vm/threads.inc).
enum : std::uint32_t {
    interrupt_requested = 1u, interrupt_poll_set = 2u, interrupt_stop = 4u, interrupt_mark = 8u, interrupt_output = 16u, interrupt_pass = 32u, interrupt_turn = 64u,
    interrupt_record = 128u
};
inline constinit std::atomic<std::uint32_t> interrupt_state{0};
#if !defined(SNAKEHEAD_MCU)
// (interrupt_record: the register VM is to write what types came, by this: runtime/vm/record.inc)
inline constinit void (*record_wanted)() = nullptr;
#endif
// a signal handler may touch it: it must be lock-free on every target (a microcontroller has no
// signals; Cortex-M0+ has no atomic read-modify-write, and the board port's atomics turn
// interrupts off around one: docs/design/microcontroller.md)
#if !defined(SNAKEHEAD_MCU)
static_assert(std::atomic<std::uint32_t>::is_always_lock_free);
#endif

// A safe point found the state non-zero: delivers a request (KeyboardInterrupt pending, false),
// or counts down to the poll callback. Not inlined.
SNAKEHEAD_RAISES SNAKEHEAD_COLD bool safepoint_slow();
#if defined(SNAKEHEAD_THREADS)
// A loop's check, where a stop of every thread is asked for (threads.cpp): the compiler keeps
// what the loop's function holds in a frame.
SNAKEHEAD_COLD void loop_stop();
#endif

// The errno of the first write to a standard stream (1 stdout, 2 stderr) that failed since the last
// call, 0 for none (text.cpp).
int take_output_error(int which);
extern std::atomic<bool> output_errors_raise;   // set_stand_alone
BaseException* system_error(int code);   // OSError(code, its text), of the subclass it has

}  // namespace detail

// Ask the running script (or the next one to run) to raise KeyboardInterrupt at its next safe
// point. Async-signal-safe, from any thread.
inline void request_interrupt() noexcept
{
    detail::interrupt_state.fetch_or(detail::interrupt_requested, std::memory_order_relaxed);
}

// Whether a request waits for a safe point (one the host made and no script code has taken yet).
inline bool interrupt_pending() noexcept
{
    return (detail::interrupt_state.load(std::memory_order_relaxed) & detail::interrupt_requested) != 0;
}

// Whether the calling thread takes interrupt requests at its safe points (every thread does but
// those that say not: a job's workers).
void set_takes_interrupts(bool takes) noexcept;
bool takes_interrupts() noexcept;

// The host's poll callback (null: none). It is called at a safe point of the thread that set it
// (no other thread polls), once every `every` of its safe points at which no request waits
// (every 0 is taken as 1); when it returns true, KeyboardInterrupt is raised there as for a
// request. It must run no script code and re-enter nothing (safe points sit where the analyses
// keep their facts). Set it while no script code runs.
//
// Cost: while a callback is set, every safe point of every thread leaves the fast path for an
// out-of-line call (a few nanoseconds: a thread-local count and a compare; the callback itself
// once in `every`), so a loop that the C++ compiler kept tight pays that per block of steps or
// per iteration. A host that can poll from a thread of its own instead (a watcher that calls
// request_interrupt() when it sees the condition) keeps the fast path and needs no callback.
using interrupt_poll = bool (*)(void* data);
void set_interrupt_poll(interrupt_poll poll, void* data, std::uint32_t every = 1024);

// A safe point: true to go on; false with KeyboardInterrupt pending.
[[nodiscard]] SNAKEHEAD_INLINE bool safepoint()
{
    if (detail::interrupt_state.load(std::memory_order_relaxed) != 0) [[unlikely]] {
#if defined(SNAKEHEAD_THREADS)
        // (not at a function's entry, enter_and_poll: its arguments may be in no frame there)
        if ((detail::interrupt_state.load(std::memory_order_relaxed) & (detail::interrupt_stop | detail::interrupt_mark)) != 0)
            detail::loop_stop();
#endif
        return detail::safepoint_slow();
    }
    return true;
}

// Whether a loop of the quick way through a function (compiler/ocaml/src/lower/twin.ml) has to leave for one with safe points
[[nodiscard]] SNAKEHEAD_INLINE bool quick_poll() noexcept { return detail::interrupt_state.load(std::memory_order_relaxed) != 0; }

// A safe point that a module of stdlib/ takes itself, whose functions have none of their own: after a
// call of the system that a signal interrupted, before it is made again (io; PEP 475).
SNAKEHEAD_RAISES SNAKEHEAD_INLINE void check_signals() { static_cast<void>(safepoint()); }

// The depth count of a function's entry (enter(), errors.hpp) with its safe point: the one branch
// taken out of line tells the two apart.
[[nodiscard]] SNAKEHEAD_INLINE bool enter_and_poll()
{
    Context& c = ctx();
    expect_clear("at a function's entry");
    if (!count_in(c)) [[unlikely]] {
        raise_recursion();
        return false;
    }
    // (not safepoint(): in a program with threads that may stop, and the arguments may be in no frame here)
    if (detail::interrupt_state.load(std::memory_order_relaxed) != 0 && !detail::safepoint_slow()) [[unlikely]] {
        count_out(c);
        return false;
    }
    return true;
}

// -- strip-mined range loops (COMPILER.md "Interrupt checks") ------------------------------------
//
// A range loop that polls runs in blocks of at most poll_block_steps steps: the safe point once
// per block, the block's own loop without one, so that the C++ compiler can unroll, vectorise or
// fold it as it would the loop without a check. 4096: the test costs under 0.03% of the cheapest
// body, a block keeps every unroll and vector width whole, and the time between two safe points
// stays 4096 bodies (microseconds for a body of arithmetic). The compiler's leaf exemption
// (Effects.short_range_steps) is the same number.
inline constexpr std::uint64_t poll_block_steps = 4096;

// The steps of the next block of a loop counted down by its steps left (`left`).
SNAKEHEAD_INLINE std::uint64_t range_block_steps(std::uint64_t left)
{
    return left < poll_block_steps ? left : poll_block_steps;
}

// The end of the next block of a loop from i towards stop (exclusive) by step (not 0): i plus
// poll_block_steps steps where that is short of stop, else stop. No overflow: the span and the
// block are compared on 64 unsigned bits, and the sum is formed only when it is short of stop.
SNAKEHEAD_INLINE std::int64_t range_block_end(std::int64_t i, std::int64_t stop, std::int64_t step)
{
    if (step > 0) {
        if (i >= stop)
            return stop;
        const std::uint64_t span = static_cast<std::uint64_t>(stop) - static_cast<std::uint64_t>(i);
        const std::uint64_t k = static_cast<std::uint64_t>(step);
        if (k > (span - 1) / poll_block_steps)
            return stop;
        return static_cast<std::int64_t>(static_cast<std::uint64_t>(i) + k * poll_block_steps);
    }
    if (i <= stop)
        return stop;
    const std::uint64_t span = static_cast<std::uint64_t>(i) - static_cast<std::uint64_t>(stop);
    const std::uint64_t k = 0 - static_cast<std::uint64_t>(step);
    if (k > (span - 1) / poll_block_steps)
        return stop;
    return static_cast<std::int64_t>(static_cast<std::uint64_t>(i) - k * poll_block_steps);
}

// A stand-alone program's handler of SIGINT (the console's Ctrl+C on Windows): run_main installs
// it. Nothing on WebAssembly.
void catch_sigint();

// A stand-alone program (run_main, the register VM's program), as CPython sets itself up: a write to a
// pipe nobody reads gives EPIPE (BrokenPipeError), not a SIGPIPE that ends the process, and an error of
// the standard output is raised in the program. Never in a host's process, whose signals are its own.
void set_stand_alone();

// The program's end: the standard output flushed; [status], or CPython's 120 with a line on stderr if it
// could not be written.
int finish_output(int status);

namespace detail {
// run_main's status after an uncaught KeyboardInterrupt (its report written), as CPython's: the
// process killed by SIGINT; STATUS_CONTROL_C_EXIT on Windows; 130 on WebAssembly.
int interrupted_exit();
}  // namespace detail

}  // namespace snakehead
