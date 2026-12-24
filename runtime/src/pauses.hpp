// SPDX-License-Identifier: MIT
// Snakehead runtime: how long the collector holds a thread up, by cause (docs/memory.md, "The pauses of
// threads"). Only in a build with SNAKEHEAD_PAUSE_REPORT, for the benchmarks (bench/threads): core.cpp
// and threads.cpp time what they do with a Timed, and the program's end prints the table on stderr.
#pragma once

#if defined(SNAKEHEAD_PAUSE_REPORT)
#ifndef SNAKEHEAD_IN_MODULE
#include <cstdint>
#endif

namespace snakehead::detail {

enum class Pause : std::uint8_t {
    step,        // a safe point that did anything: all of what follows that it did
    region,      // of it, the step of the thread's own region
    marking,     // a piece of the shared heap's marking
    helping,     // of it, a blocked thread's region
    sweeping,    // a piece of the shared heap's sweep
    stopped,     // the wait of a thread that another has stopped
    first_stop,  // a stop, from its request to the threads let go
    last_stop,
    full_stop,
    held,        // of each stop, from every thread stopped to the threads let go: the collector's own work
    change,      // a change of a shared object that first marks what the object refers to
    count
};

// The time from its making to its end, of the clock and of the calling thread's CPU.
class Timed {
public:
    explicit Timed(Pause cause) noexcept;
    ~Timed() { end(); }
    void end() noexcept;
    void drop() noexcept { cause_ = Pause::count; }   // (nothing was done)
    Timed(const Timed&) = delete;
    Timed& operator=(const Timed&) = delete;

private:
    Pause cause_;
    std::uint64_t wall_, cpu_;
};

void report_pauses();

}  // namespace snakehead::detail
#endif
