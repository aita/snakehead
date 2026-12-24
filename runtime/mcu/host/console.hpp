// SPDX-License-Identifier: MIT
// The host API `console` of the boards without an operating system (docs/design/consoles.md):
// the frame, the buttons, the clock and the collector, for a program of typed Python. A board
// gives the snakehead_console_* functions; console.py is its CPython twin.
#pragma once

#include <cstdint>

#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/mini.hpp"

extern "C" {
std::uint32_t snakehead_console_frame(void);          // the vertical blanks since the start
void snakehead_console_wait_frame(void);              // until the next one
std::uint32_t snakehead_console_buttons(void);        // a bit for each button held
std::uint64_t snakehead_console_cycles(void);         // the CPU's cycles since the start
}

namespace console {

inline std::int64_t frame() noexcept { return snakehead_console_frame(); }
inline void wait_frame() noexcept { snakehead_console_wait_frame(); }
inline std::int64_t buttons() noexcept { return snakehead_console_buttons(); }
inline std::int64_t cycles() noexcept { return static_cast<std::int64_t>(snakehead_console_cycles()); }

// A whole collection now; the microseconds it took.
inline std::int64_t collect() noexcept
{
    static_cast<void>(snakehead::gc::collect());
    return static_cast<std::int64_t>(snakehead::gc::mini::figures().last_pause_us);
}

// What the collector has done: its collections, the longest pause (us), the bytes live after the
// last one and those free now.
inline std::int64_t collections() noexcept { return static_cast<std::int64_t>(snakehead::gc::mini::figures().collections); }
inline std::int64_t longest_pause() noexcept { return static_cast<std::int64_t>(snakehead::gc::mini::figures().longest_pause_us); }
inline std::int64_t live_bytes() noexcept { return static_cast<std::int64_t>(snakehead::gc::mini::figures().live_bytes); }
inline std::int64_t free_bytes() noexcept { return static_cast<std::int64_t>(snakehead::gc::mini::figures().free_bytes); }

}  // namespace console
