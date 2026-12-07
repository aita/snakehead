// The interrupt check's host (hand-written host code, SPEC.md 4.6): what an engine's stop button,
// a watchdog or Ctrl+C does to a running script, called from the script itself so that the
// request lands at a known point.
module;

#include <csignal>
#include <cstdint>

export module interrupter;

import snakehead;

namespace interrupter {

std::int64_t polls_left = 0;

// The poll callback: true (interrupt) at its polls_left-th call, which also takes it away.
bool poll_once(void*)
{
    if (--polls_left > 0)
        return false;
    snakehead::set_interrupt_poll(nullptr, nullptr);
    return true;
}

}  // namespace interrupter

export namespace interrupter {

// SIGINT, as Ctrl+C sends it: the stand-alone program's handler (run_main) requests the interrupt.
// On Windows, where the console's Ctrl+C event would reach every process on the console, the
// request itself.
void send_sigint() noexcept
{
#if defined(_WIN32)
    snakehead::request_interrupt();
#else
    std::raise(SIGINT);
#endif
}

// What a host does from another thread or its own code: snakehead::request_interrupt().
void request() noexcept { snakehead::request_interrupt(); }

// Whether a request waits for a safe point.
bool pending() noexcept { return snakehead::interrupt_pending(); }

// A poll callback that interrupts at the k-th safe point from now (checked at every one).
void poll_after(std::int64_t k) noexcept
{
    polls_left = k;
    snakehead::set_interrupt_poll(poll_once, nullptr, 1);
}

}  // namespace interrupter
