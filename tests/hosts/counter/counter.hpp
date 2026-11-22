// A host API as a header (hand-written host code, not generated): the counter
// test's host. `snakehead stubgen` (counter.snkstub) describes it as counter.pyi;
// counter.py is its CPython twin.
#pragma once

#include <cstdint>
#include <string>
#include <string_view>

namespace counter {

inline std::int64_t total_value = 0;

inline void add(std::int64_t n) { total_value += n; }
inline std::int64_t total() { return total_value; }

// Strings cross as UTF-8 with a length; the result is copied by the caller.
inline std::string_view label(std::string_view name)
{
    static std::string text;
    text = std::string(name) + "!";
    return text;
}

// A fixed-width value both ways: script code passes and gets an f32.
inline float scale(float f) { return static_cast<float>(total_value) * f; }

// Not usable from script code: a bare char pointer has no length.
inline const char* legacy_name() { return "counter"; }

}  // namespace counter
