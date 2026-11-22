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

SNAKEHEAD_EXPORT namespace snakehead::sys {

extern snakehead::list<snakehead::str> argv;

}  // namespace snakehead::sys

SNAKEHEAD_EXPORT namespace snakehead {

// int(s) for a decimal string (ValueError is not needed by the step 0 corpus).
Int parse_int(const str& s);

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
