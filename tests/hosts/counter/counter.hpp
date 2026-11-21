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

// Not usable from script code yet: f32 values have no Python arithmetic in snakehead
// so far, and a bare char pointer has no length.
inline void scale(float f) { (void)f; }
inline const char* legacy_name() { return "counter"; }

}  // namespace counter
