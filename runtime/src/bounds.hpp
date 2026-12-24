// SPDX-License-Identifier: MIT
// What str.cpp and bytes.cpp share (the runtime's own, not installed). Included after
// snakehead/int.hpp's Bound and snakehead/core/text.hpp, by those two files only.
#pragma once

namespace snakehead::detail {

// The bounds a and b of s[start:end], a sequence of n: code points or bytes (a may be past n)
inline void adjust(Bound start, Bound end, std::int64_t n, std::int64_t& a, std::int64_t& b)
{
    const snk_bounds r = snk_adjust_range(start.given, start.value, end.given, end.value, n);
    a = r.begin;
    b = r.end;
}

}  // namespace snakehead::detail
