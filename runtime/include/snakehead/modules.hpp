// SPDX-License-Identifier: MIT AND PSF-2.0
// The runtime's part of the standard library: math's libm functions, random (CPython's MT19937,
// so a seeded program draws the same numbers), time's clocks and sleep, sys.argv.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <cfloat>
#include <cmath>
#include <cstdint>
#include <variant>
#endif

#include "list.hpp"
#include "str.hpp"

// math (snakehead/stdlib/math.py declares these with @cpp, Stdmods.externs): libm's results,
// with CPython 3.14's mathmodule.c errors (a ValueError or OverflowError fault, its message).
// Those that can fault are inline, so the fault is reported at the caller's line; src/math.cpp
// has the rest.
//
// Adapted from CPython 3.14's Modules/mathmodule.c: math_1 and its domain error's text
// (math_1, is_error), log_of (loghelper's check of a float), gamma's and lgamma's errors
// (m_tgamma, m_lgamma), fmod (math_fmod_impl), remainder (math_2 with m_remainder), pow with
// odd_y (math_pow_impl), fma (math_fma_impl), ldexp (math_ldexp_impl), frexp and modf
// (math_frexp_impl, math_modf_impl) and nextafter_steps' check; and whole from the errors of
// Objects/longobject.c's PyLong_FromDouble.
// Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
// Agreement, with the rest of CPython's LICENSE (snakehead/runtime/LICENSE-CPYTHON). Changes: C++
// on doubles and 64-bit ints, an error as a fault (FaultKind and its message) instead of a set
// exception; the results of the platform's libm (std::tgamma and std::lgamma, not CPython's own
// m_tgamma and m_lgamma; std::remainder); frexp and modf as two functions each; ldexp's
// exponent a 64-bit int.
SNAKEHEAD_EXPORT namespace snakehead::math {

namespace detail {

// math_1's domain error naming the argument ("expected a nonnegative input, got -1.0")
template <class Text>
[[noreturn]] SNAKEHEAD_INLINE void domain_error_of(Text before, double x)
{
    fault_built(FaultKind::ValueError, [&] {
        std::string message = before;
        message += ", got ";
        message += to_text(x);
        return message;
    });
}

// CPython's math_1: [r] = f([x]); a nan from a number is a domain error, an infinity from a
// finite number an overflow ([can_overflow]) or a domain error (a pole); [message] the domain
// error's text before the argument, or none ("math domain error")
SNAKEHEAD_INLINE double math_1(double x, double r, bool can_overflow, const char* message = nullptr)
{
    if ((std::isnan(r) && !std::isnan(x)) || (std::isinf(r) && std::isfinite(x))) [[unlikely]] {
        if (std::isinf(r) && can_overflow)
            fault(FaultKind::OverflowError, "math range error");
        if (message)
            domain_error_of(message, x);
        fault(FaultKind::ValueError, "math domain error");
    }
    return r;
}

// CPython's loghelper of a float: a number not above zero (-inf too) is a domain error naming it
// (an int converted to a float is named too, where CPython's text of an int has no value)
SNAKEHEAD_INLINE double log_of(double x, double r)
{
    if (!std::isnan(x) && !(x > 0.0)) [[unlikely]]
        domain_error_of("expected a positive input", x);   // "..., got 0.0", as of a float
    return r;
}

// CPython's PyLong_FromDouble of a whole float; past 64 bits an OverflowError, as for any int
SNAKEHEAD_INLINE Int whole(double r)
{
    if (!(r >= -9223372036854775808.0 && r < 9223372036854775808.0)) [[unlikely]] {
        if (std::isinf(r))
            fault(FaultKind::OverflowError, "cannot convert float infinity to integer");
        if (std::isnan(r))
            fault(FaultKind::ValueError, "cannot convert float NaN to integer");
        fault_overflow();
    }
    return static_cast<std::int64_t>(r);
}

double nextafter_steps(double x, double y, std::uint64_t steps);

}  // namespace detail

SNAKEHEAD_INLINE double sqrt(double x) { return detail::math_1(x, std::sqrt(x), false, "expected a nonnegative input"); }
SNAKEHEAD_INLINE double exp(double x) { return detail::math_1(x, std::exp(x), true); }
SNAKEHEAD_INLINE double exp2(double x) { return detail::math_1(x, std::exp2(x), true); }
SNAKEHEAD_INLINE double expm1(double x) { return detail::math_1(x, std::expm1(x), true); }
SNAKEHEAD_INLINE double log(double x) { return detail::log_of(x, std::log(x)); }
SNAKEHEAD_INLINE double log2(double x) { return detail::log_of(x, std::log2(x)); }
SNAKEHEAD_INLINE double log10(double x) { return detail::log_of(x, std::log10(x)); }
SNAKEHEAD_INLINE double log1p(double x) { return detail::math_1(x, std::log1p(x), false, "expected argument value > -1"); }
SNAKEHEAD_INLINE double sin(double x) { return detail::math_1(x, std::sin(x), false, "expected a finite input"); }
SNAKEHEAD_INLINE double cos(double x) { return detail::math_1(x, std::cos(x), false, "expected a finite input"); }
SNAKEHEAD_INLINE double tan(double x) { return detail::math_1(x, std::tan(x), false, "expected a finite input"); }
SNAKEHEAD_INLINE double asin(double x) { return detail::math_1(x, std::asin(x), false, "expected a number in range from -1 up to 1"); }
SNAKEHEAD_INLINE double acos(double x) { return detail::math_1(x, std::acos(x), false, "expected a number in range from -1 up to 1"); }
SNAKEHEAD_INLINE double atan(double x) { return detail::math_1(x, std::atan(x), false); }
SNAKEHEAD_INLINE double sinh(double x) { return detail::math_1(x, std::sinh(x), true); }
SNAKEHEAD_INLINE double cosh(double x) { return detail::math_1(x, std::cosh(x), true); }
SNAKEHEAD_INLINE double tanh(double x) { return detail::math_1(x, std::tanh(x), false); }
SNAKEHEAD_INLINE double asinh(double x) { return detail::math_1(x, std::asinh(x), false); }
SNAKEHEAD_INLINE double acosh(double x) { return detail::math_1(x, std::acosh(x), false, "expected argument value not less than 1"); }
SNAKEHEAD_INLINE double atanh(double x) { return detail::math_1(x, std::atanh(x), false, "expected a number between -1 and 1"); }
SNAKEHEAD_INLINE double cbrt(double x) { return detail::math_1(x, std::cbrt(x), false); }
inline double erf(double x) { return std::erf(x); }
inline double erfc(double x) { return std::erfc(x); }
inline double fabs(double x) { return std::fabs(x); }
inline double atan2(double y, double x) { return std::atan2(y, x); }
inline double copysign(double x, double y) { return std::copysign(x, y); }

// CPython's m_tgamma's errors: a pole (zero, a negative integer) or -inf is a domain error, a
// finite argument whose result is infinite an overflow
SNAKEHEAD_INLINE double gamma(double x)
{
    if (std::isnan(x) || x == HUGE_VAL)
        return x;
    if (x == -HUGE_VAL || x == 0.0 || (x < 0.0 && x == std::floor(x))) [[unlikely]]
        detail::domain_error_of("expected a noninteger or positive integer", x);
    const double r = std::tgamma(x);
    if (std::isinf(r)) [[unlikely]]
        fault(FaultKind::OverflowError, "math range error");
    return r;
}

// CPython's m_lgamma's errors: a pole is a domain error (an infinity gives inf), a finite
// argument whose result is infinite an overflow
SNAKEHEAD_INLINE double lgamma(double x)
{
    if (std::isnan(x))
        return x;
    if (std::isinf(x))
        return HUGE_VAL;
    if (x <= 0.0 && x == std::floor(x)) [[unlikely]]
        detail::domain_error_of("expected a noninteger or positive integer", x);
    const double r = std::lgamma(x);
    if (std::isinf(r)) [[unlikely]]
        fault(FaultKind::OverflowError, "math range error");
    return r;
}

SNAKEHEAD_INLINE double fmod(double x, double y)
{
    if (std::isinf(y) && std::isfinite(x))   // fmod(x, ±inf) is x for a finite x
        return x;
    const double r = std::fmod(x, y);
    if (std::isnan(r) && !std::isnan(x) && !std::isnan(y)) [[unlikely]]
        fault(FaultKind::ValueError, "math domain error");
    return r;
}

// CPython's math_2 with m_remainder: a nan from numbers is a domain error
SNAKEHEAD_INLINE double remainder(double x, double y)
{
    const double r = std::remainder(x, y);
    if (std::isnan(r) && !std::isnan(x) && !std::isnan(y)) [[unlikely]]
        fault(FaultKind::ValueError, "math domain error");
    return r;
}

// CPython's math_pow: IEEE's special values directly, finite ** finite through libm
SNAKEHEAD_INLINE double pow(double x, double y)
{
    if (!std::isfinite(x) || !std::isfinite(y)) {
        if (std::isnan(x))
            return y == 0.0 ? 1.0 : x;   // nan ** 0 is 1
        if (std::isnan(y))
            return x == 1.0 ? 1.0 : y;   // 1 ** nan is 1
        if (std::isinf(x)) {
            const bool odd_y = std::isfinite(y) && std::fmod(std::fabs(y), 2.0) == 1.0;
            if (y > 0.0)
                return odd_y ? x : std::fabs(x);
            if (y == 0.0)
                return 1.0;
            return odd_y ? std::copysign(0.0, x) : 0.0;
        }
        // y is infinite
        if (std::fabs(x) == 1.0)
            return 1.0;
        if (y > 0.0 && std::fabs(x) > 1.0)
            return y;
        if (y < 0.0 && std::fabs(x) < 1.0)
            return -y;   // +inf
        return 0.0;
    }
    const double r = std::pow(x, y);
    if (!std::isfinite(r)) [[unlikely]] {
        // a nan: a negative number to a non-integer power; an infinity: zero to a negative power
        // (a domain error), or an overflow
        if (std::isnan(r) || x == 0.0)
            fault(FaultKind::ValueError, "math domain error");
        fault(FaultKind::OverflowError, "math range error");
    }
    return r;
}

SNAKEHEAD_INLINE double fma(double x, double y, double z)
{
    const double r = std::fma(x, y, z);
    if (!std::isfinite(r)) [[unlikely]] {
        if (std::isnan(r)) {
            if (!std::isnan(x) && !std::isnan(y) && !std::isnan(z))
                fault(FaultKind::ValueError, "invalid operation in fma");
        }
        else if (std::isfinite(x) && std::isfinite(y) && std::isfinite(z))
            fault(FaultKind::OverflowError, "overflow in fma");
    }
    return r;
}

SNAKEHEAD_INLINE double ldexp(double x, Int i)
{
    const std::int64_t e = i.value();
    if (x == 0.0 || !std::isfinite(x))   // nans, zeros and infinities are themselves
        return x;
    if (e < -2147483647 - 1)
        return std::copysign(0.0, x);
    double r = e > 2147483647 ? HUGE_VAL : std::ldexp(x, static_cast<int>(e));
#ifdef _MSC_VER
    // As math_ldexp_impl: MSVC's ldexp can round a denormal (or zero) result twice. Shift x into
    // the smallest normal binade, which is exact, and let one multiplication round into the
    // denormal range.
    if (DBL_MIN > std::fabs(r)) {
        int xe = 0;
        const double m = std::frexp(x, &xe);              // x = m * 2**xe, 0.5 <= |m| < 1
        const std::int64_t target = static_cast<std::int64_t>(xe) + e;   // the result's binary exponent
        if (target < -1100)
            return std::copysign(0.0, x);
        r = std::ldexp(m, -1021) * std::ldexp(1.0, static_cast<int>(target + 1021));
    }
#endif
    if (std::isinf(r)) [[unlikely]]
        fault(FaultKind::OverflowError, "math range error");
    return r;
}

// frexp() and modf() as two values each
inline double frexp_mantissa(double x)
{
    if (std::isnan(x) || std::isinf(x) || x == 0.0)
        return x;
    int e = 0;
    return std::frexp(x, &e);
}

inline Int frexp_exponent(double x)
{
    if (std::isnan(x) || std::isinf(x) || x == 0.0)
        return 0;
    int e = 0;
    std::frexp(x, &e);
    return e;
}

inline double modf_fraction(double x)
{
    if (std::isinf(x))
        return std::copysign(0.0, x);
    double integer = 0.0;
    return std::modf(x, &integer);
}

inline double modf_integer(double x)
{
    if (std::isinf(x))
        return x;
    double integer = 0.0;
    std::modf(x, &integer);
    return integer;
}

// floor(), ceil() and trunc() of a float: an int
SNAKEHEAD_INLINE Int floor(double x) { return detail::whole(std::floor(x)); }
SNAKEHEAD_INLINE Int ceil(double x) { return detail::whole(std::ceil(x)); }
SNAKEHEAD_INLINE Int trunc(double x) { return detail::whole(std::trunc(x)); }

inline bool isnan(double x) { return std::isnan(x); }
inline bool isinf(double x) { return std::isinf(x); }
inline bool isfinite(double x) { return std::isfinite(x); }

inline double nextafter(double x, double y) { return std::nextafter(x, y); }

// nextafter(x, y, steps=n): CPython's, on the floats' bits
SNAKEHEAD_INLINE double nextafter_steps(double x, double y, Int steps)
{
    if (steps.value() < 0) [[unlikely]]
        fault(FaultKind::ValueError, "steps must be a non-negative integer");
    return detail::nextafter_steps(x, y, static_cast<std::uint64_t>(steps.value()));
}

double ulp(double x);

// hypot() and dist(): the Euclidean norm of the absolute values [v], [max] the largest of them,
// CPython's vector_norm (an accurate sum of squares)
double vector_norm(const snakehead::list<double>& v, double max, bool found_nan);

}  // namespace snakehead::math

SNAKEHEAD_EXPORT namespace snakehead::random {

void seed(Int n);   // random.seed(n) for an int n
double random();             // random.random()

}  // namespace snakehead::random

// time (snakehead/stdlib/time.py declares these with @cpp): the monotonic clock (perf_counter and
// monotonic, as CPython's on Linux: one clock), the system clock, and sleep
SNAKEHEAD_EXPORT namespace snakehead::time {

double perf_counter();
Int perf_counter_ns();
double time();
Int time_ns();
void sleep_seconds(double seconds);

// time.sleep(secs) of a float: CPython's errors, in its order: a nan length, a length whose
// nanoseconds pass a 64-bit int (CPython's PyTime_t: about 292 years either way, infinities too),
// a negative length. The OverflowError's text is CPython's (3.14, Linux and Windows alike).
SNAKEHEAD_INLINE void sleep_float(double seconds)
{
    if (std::isnan(seconds)) [[unlikely]]
        fault(FaultKind::ValueError, "Invalid value NaN (not a number)");
    const double ns = seconds * 1e9;
    if (!(ns >= -9223372036854775808.0 && ns < 9223372036854775808.0)) [[unlikely]]
        fault(FaultKind::OverflowError, "timestamp out of range for platform time_t");
    if (seconds < 0.0) [[unlikely]]
        fault(FaultKind::ValueError, "sleep length must be non-negative");
    sleep_seconds(seconds);
}

// time.sleep(secs) of an int: not through a float, whose text for an overflow differs. A count
// of seconds whose nanoseconds pass a 64-bit int (past 9223372036 either way) is CPython's
// OverflowError for an int, then a negative length is its ValueError.
SNAKEHEAD_INLINE void sleep_int(Int seconds)
{
    const std::int64_t s = seconds.value();
    if (s > 9223372036 || s < -9223372036) [[unlikely]]
        fault(FaultKind::OverflowError, "timestamp too large to convert to C PyTime_t");
    if (s < 0) [[unlikely]]
        fault(FaultKind::ValueError, "sleep length must be non-negative");
    sleep_seconds(static_cast<double>(s));
}

// time.sleep(secs), declared `secs: int | float`, which lowers to std::variant<double, Int>: one function, so
// a fault is reported at the caller's line
SNAKEHEAD_INLINE void sleep(const std::variant<double, Int>& seconds)
{
    if (std::holds_alternative<Int>(seconds))
        sleep_int(std::get<Int>(seconds));
    else
        sleep_float(std::get<double>(seconds));
}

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
// ValueError otherwise, as CPython raises. A value beyond 64 bits is a ValueError too
// (SPEC.md 8.1 item 20): CPython gives the larger int.
// Inline: the fault is then reported at the caller's line.
namespace detail {
// int(s) of a value beyond 64 bits: a catchable ValueError, worded as CPython's conversion
// errors are (CPython gives the larger int; SPEC.md 8.1 item 20)
[[noreturn]] SNAKEHEAD_INLINE void fault_int_too_big(const str& s)
{
    fault_built(FaultKind::ValueError, [&] {
        std::string message = "int() result does not fit in 64 bits (Snakehead's int is 64-bit, SPEC.md 8.1): ";
        message += repr(s).view();
        return message;
    });
}
}  // namespace detail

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
        detail::fault_int_too_big(s);
    return value;
}

// int(s, base): CPython's syntax for a base in 2..36, or 0 with a 0x/0o/0b prefix; ValueError
// otherwise, with CPython's messages; a value beyond 64 bits a ValueError, as for int(s).
SNAKEHEAD_INLINE Int parse_int_base(const str& s, Int base)
{
    std::int64_t value = 0;
    const int status = detail::parse_int_base(s.view(), static_cast<int>(base.value()), value);
    if (status == 1) [[unlikely]] {
        fault_built(FaultKind::ValueError, [&] {
            std::string message = "invalid literal for int() with base ";
            message += std::to_string(base.value());
            message += ": ";
            message += repr(s).view();
            return message;
        });
    }
    if (status == 2) [[unlikely]]
        detail::fault_int_too_big(s);
    if (status == 3) [[unlikely]]
        fault(FaultKind::ValueError, "int() base must be >= 2 and <= 36, or 0");
    return value;
}

// int(f) for a float: toward zero; nan is a ValueError and an infinity an OverflowError, as
// CPython raises them; a value beyond 64 bits is an int's overflow (a fault until C9).
SNAKEHEAD_INLINE Int to_int(double f)
{
    if (!(f >= -9223372036854775808.0 && f < 9223372036854775808.0)) [[unlikely]] {
        if (std::isnan(f))
            fault(FaultKind::ValueError, "cannot convert float NaN to integer");
        if (std::isinf(f))
            fault(FaultKind::OverflowError, "cannot convert float infinity to integer");
        fault_overflow();
    }
    return static_cast<std::int64_t>(f);
}

// abs(x) for a float
inline double abs(double x) { return std::fabs(x); }

// abs(x) for an int: the most negative int, whose negation does not fit, wraps to itself
SNAKEHEAD_INLINE Int abs_int(Int x) { return x.value() < 0 ? -x : x; }

}  // namespace snakehead
