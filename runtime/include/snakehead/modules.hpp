// The standard library allowlist, step 0 part: math, random (CPython's MT19937,
// so a seeded program draws the same numbers), time.perf_counter, sys.argv.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <cmath>
#include <cstdint>
#endif

#include "list.hpp"
#include "str.hpp"

SNAKEHEAD_EXPORT namespace snakehead::math {

inline constexpr double pi = 3.141592653589793;

// math.sqrt: a ValueError fault below zero, as in Python (NaN stays NaN).
SNAKEHEAD_INLINE double sqrt(double x)
{
    if (x < 0.0) [[unlikely]]
        fault_math_domain();
    return std::sqrt(x);
}
inline double sin(double x) { return std::sin(x); }
inline double cos(double x) { return std::cos(x); }
inline double fabs(double x) { return std::fabs(x); }

}  // namespace snakehead::math

SNAKEHEAD_EXPORT namespace snakehead::random {

void seed(Int n);   // random.seed(n) for an int n
double random();             // random.random()

}  // namespace snakehead::random

SNAKEHEAD_EXPORT namespace snakehead::time {

double perf_counter();

}  // namespace snakehead::time

SNAKEHEAD_EXPORT namespace snakehead {

// snakehead.third_party_notices(): the text of THIRD-PARTY-NOTICES.txt, which snakehead build
// writes beside every program (the runtime's and the standard modules' notices, from
// licenses/notices.toml; src/notices.cpp is generated), followed by what the program's hosts
// added with add_third_party_notices (an engine's own, before main runs), for a credits screen.
str third_party_notices();
void add_third_party_notices(const char* text);

}  // namespace snakehead

SNAKEHEAD_EXPORT namespace snakehead::sys {

extern snakehead::list<snakehead::str> argv;

}  // namespace snakehead::sys

SNAKEHEAD_EXPORT namespace snakehead {

// int(s): Python's syntax (surrounding whitespace, a sign, underscores between digits);
// ValueError otherwise, as CPython raises; OverflowError beyond 64 bits, as for any int.
// Inline: the fault is then reported at the caller's line.
SNAKEHEAD_INLINE Int parse_int(const str& s)
{
    std::int64_t value = 0;
    const int status = detail::parse_int(s.view(), value);
    if (status == 1) [[unlikely]] {
        fault_built(FaultKind::ValueError, [&] {
            std::string message = "invalid literal for int() with base 10: ";
            message += repr(s).view();
            return message;
        });
    }
    if (status == 2) [[unlikely]]
        fault_overflow();
    return value;
}

// int(f) for a float: toward zero; a fault where Python raises (NaN, infinities,
// values beyond 64 bits).
SNAKEHEAD_INLINE Int to_int(double f)
{
    if (!(f >= -9223372036854775808.0 && f < 9223372036854775808.0)) [[unlikely]]
        fault_overflow();
    return static_cast<std::int64_t>(f);
}

// abs(x) for a float
inline double abs(double x) { return std::fabs(x); }

// abs(x) for an int: an OverflowError fault for the one value whose negation does not fit
SNAKEHEAD_INLINE Int abs_int(Int x) { return x.value() < 0 ? -x : x; }

}  // namespace snakehead
