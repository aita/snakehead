// A host API as a header (hand-written host code, not generated): the counter
// test's host. `snakehead stubgen` (counter.stubgen.py) describes it as counter.pyi;
// counter.py is its CPython twin.
#pragma once

#include <cstdint>
#include <string>
#include <string_view>

#include "snakehead/host.h"

namespace counter {

inline std::int64_t total_value = 0;

inline void add(std::int64_t n) noexcept { total_value += n; }
inline std::int64_t total() noexcept { return total_value; }

// Strings cross as UTF-8 with a length; the result is copied by the caller.
inline std::string_view label(std::string_view name) noexcept
{
    static std::string text;
    text = std::string(name) + "!";
    return text;
}

// A fixed-width value both ways: script code passes and gets an f32.
inline float scale(float f) noexcept { return static_cast<float>(total_value) * f; }

// A fault reported to the script code that called: ZeroDivisionError when per is 0, raised
// as this returns (snakehead/host.h), so no host frame is jumped over.
inline std::int64_t share(std::int64_t per) noexcept
{
    if (per == 0) {
        static constexpr char text[] = "share of 0";
        snakehead_host_fault("ZeroDivisionError", text, sizeof text - 1);
        return 0;
    }
    return total_value / per;
}

// Not usable from script code: a bare char pointer has no length.
inline const char* legacy_name() { return "counter"; }

}  // namespace counter
