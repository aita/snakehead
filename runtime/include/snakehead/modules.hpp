// SPDX-License-Identifier: MIT AND PSF-2.0
// The runtime's part of the standard library: math's libm functions, random (CPython's MT19937,
// so a seeded program draws the same numbers), time's clocks and sleep, sys.argv.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <bit>
#include <cfloat>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <limits>
#include <variant>
#endif

#include "bytes.hpp"
#include "list.hpp"
#include "str.hpp"

// math (snakehead/stdlib/math.py declares these with @cpp, Stdmods.externs): libm's results,
// with CPython 3.14's mathmodule.c errors (a ValueError or OverflowError left pending, with its
// message, and the result 0). Those that can raise are inline; src/math.cpp has the rest.
//
// Adapted from CPython 3.14's Modules/mathmodule.c: math_1 and its domain error's text
// (math_1, is_error), log_of (loghelper's check of a float), gamma's and lgamma's errors
// (m_tgamma, m_lgamma), fmod (math_fmod_impl), remainder (math_2 with m_remainder), pow with
// odd_y (math_pow_impl), fma (math_fma_impl), ldexp (math_ldexp_impl), frexp and modf
// (math_frexp_impl, math_modf_impl) and nextafter_steps' check; and whole from the errors of
// Objects/longobject.c's PyLong_FromDouble.
// Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
// Agreement, with the rest of CPython's LICENSE (snakehead/runtime/LICENSE-CPYTHON). Changes: C++
// on doubles and 64-bit ints, an error raised by kind (FaultKind and its message); gamma's and lgamma's
// values in src/math.cpp; std::remainder; frexp and modf as two functions each; ldexp's
// exponent a 64-bit int.
SNAKEHEAD_EXPORT namespace snakehead::math {

// gcd(|a|, |b|) (math.gcd's step): Euclid on machine words while both are small, else
// bigint::gcd, Lehmer's algorithm as CPython's. With SNAKEHEAD_BIGINT 0 the magnitudes are
// at most 2**(N - 1), and a gcd of that wraps, as abs() of the most negative int does.
inline Int gcd2(Int a, Int b)
{
#if SNAKEHEAD_BIGINT
    if (!a.is_small() || !b.is_small()) [[unlikely]]
        return Int::of_word(bigint::gcd(a.word(), b.word()));
#endif
    const auto mag = [](std::int64_t v) { return v < 0 ? std::uint64_t{0} - static_cast<std::uint64_t>(v) : static_cast<std::uint64_t>(v); };
    std::uint64_t x = mag(a.value()), y = mag(b.value());
    while (y != 0) {
        const std::uint64_t t = y;
        y = x % y;
        x = t;
    }
    return Int::wrapped(static_cast<std::int64_t>(x));
}

namespace detail {

// math_1's domain error naming the argument ("expected a nonnegative input, got -1.0"), pending
SNAKEHEAD_RAISES SNAKEHEAD_COLD inline void domain_error_of(const char* before, double x)
{
    raise_built(FaultKind::ValueError, [&] {
        std::string message = before;
        message += ", got ";
        message += to_text(x);
        return message;
    });
}

// CPython's math_1: [r] = f([x]); a nan from a number is a domain error, an infinity from a
// finite number an overflow ([can_overflow]) or a domain error (a pole); [message] the domain
// error's text before the argument, or none ("math domain error")
SNAKEHEAD_RAISES SNAKEHEAD_COLD inline double math_1_not_finite(double x, double r, bool can_overflow, const char* message)
{
    if ((std::isnan(r) && !std::isnan(x)) || (std::isinf(r) && std::isfinite(x))) {
        if (std::isinf(r) && can_overflow)
            raise_kind(FaultKind::OverflowError, "math range error");
        else if (message)
            domain_error_of(message, x);
        else
            raise_kind(FaultKind::ValueError, "math domain error");
        return 0.0;
    }
    return r;
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double math_1(double x, double r, bool can_overflow, const char* message = nullptr)
{
    expect_clear();
    if (std::fabs(r) <= 1.7976931348623157e308) [[likely]]   // (DBL_MAX: false for an infinity and a nan)
        return r;
    return math_1_not_finite(x, r, can_overflow, message);
}

// CPython's loghelper of a float: a number not above zero (-inf too) is a domain error naming it
// (an int converted to a float is named too, where CPython's text of an int has no value)
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double log_of(double x, double r)
{
    expect_clear();
    if (!std::isnan(x) && !(x > 0.0)) [[unlikely]]
        return domain_error_of("expected a positive input", x), 0.0;   // "..., got 0.0", as of a float
    return r;
}

// CPython's PyLong_FromDouble of a whole float: an infinity or a nan pending (the result 0); past
// 64 bits a big int (with int = "native" an int's overflow, a fault)
SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int whole(double r)
{
    expect_clear();
    if (!snakehead::detail::word_holds(r)) [[unlikely]] {
        if (std::isinf(r))
            return raise_kind(FaultKind::OverflowError, "cannot convert float infinity to integer"), Int{};
        if (std::isnan(r))
            return raise_kind(FaultKind::ValueError, "cannot convert float NaN to integer"), Int{};
#if SNAKEHEAD_BIGINT
        return Int::of_word(bigint::from_double(r));
#else
        return raise_kind(FaultKind::OverflowError, snakehead::detail::float_past_int), Int{};
#endif
    }
    return Int(static_cast<std::int64_t>(r));
}

double nextafter_steps(double x, double y, std::uint64_t steps);

}  // namespace detail

SNAKEHEAD_RAISES SNAKEHEAD_INLINE double sqrt(double x) { return detail::math_1(x, std::sqrt(x), false, "expected a nonnegative input"); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double exp(double x) { return detail::math_1(x, std::exp(x), true); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double exp2(double x) { return detail::math_1(x, std::exp2(x), true); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double expm1(double x) { return detail::math_1(x, std::expm1(x), true); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double log(double x) { return detail::log_of(x, std::log(x)); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double log2(double x) { return detail::log_of(x, std::log2(x)); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double log10(double x) { return detail::log_of(x, std::log10(x)); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double log1p(double x) { return detail::math_1(x, std::log1p(x), false, "expected argument value > -1"); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double sin(double x) { return detail::math_1(x, std::sin(x), false, "expected a finite input"); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double cos(double x) { return detail::math_1(x, std::cos(x), false, "expected a finite input"); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double tan(double x) { return detail::math_1(x, std::tan(x), false, "expected a finite input"); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double asin(double x) { return detail::math_1(x, std::asin(x), false, "expected a number in range from -1 up to 1"); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double acos(double x) { return detail::math_1(x, std::acos(x), false, "expected a number in range from -1 up to 1"); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double atan(double x) { return detail::math_1(x, std::atan(x), false); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double sinh(double x) { return detail::math_1(x, std::sinh(x), true); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double cosh(double x) { return detail::math_1(x, std::cosh(x), true); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double tanh(double x) { return detail::math_1(x, std::tanh(x), false); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double asinh(double x) { return detail::math_1(x, std::asinh(x), false); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double acosh(double x) { return detail::math_1(x, std::acosh(x), false, "expected argument value not less than 1"); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double atanh(double x) { return detail::math_1(x, std::atanh(x), false, "expected a number between -1 and 1"); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double cbrt(double x) { return detail::math_1(x, std::cbrt(x), false); }
inline double erf(double x) { return std::erf(x); }
inline double erfc(double x) { return std::erfc(x); }
inline double fabs(double x) { return std::fabs(x); }
inline double atan2(double y, double x) { return std::atan2(y, x); }
inline double c_hypot(double x, double y) { return std::hypot(x, y); }
inline double copysign(double x, double y) { return std::copysign(x, y); }

namespace detail {
double gamma_of(double x);    // CPython's m_tgamma and m_lgamma, of a finite x that is no pole
double lgamma_of(double x);
}  // namespace detail

// CPython's m_tgamma's errors: a pole (zero, a negative integer) or -inf is a domain error, a
// finite argument whose result is infinite an overflow
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double gamma(double x)
{
    expect_clear();
    if (std::isnan(x) || x == HUGE_VAL)
        return x;
    if (x == -HUGE_VAL || x == 0.0 || (x < 0.0 && x == std::floor(x))) [[unlikely]]
        return detail::domain_error_of("expected a noninteger or positive integer", x), 0.0;
    const double r = detail::gamma_of(x);
    if (std::isinf(r)) [[unlikely]]
        return raise_kind(FaultKind::OverflowError, "math range error"), 0.0;
    return r;
}

// CPython's m_lgamma's errors: a pole is a domain error (an infinity gives inf), a finite
// argument whose result is infinite an overflow
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double lgamma(double x)
{
    expect_clear();
    if (std::isnan(x))
        return x;
    if (std::isinf(x))
        return HUGE_VAL;
    if (x <= 0.0 && x == std::floor(x)) [[unlikely]]
        return detail::domain_error_of("expected a noninteger or positive integer", x), 0.0;
    const double r = detail::lgamma_of(x);
    if (std::isinf(r)) [[unlikely]]
        return raise_kind(FaultKind::OverflowError, "math range error"), 0.0;
    return r;
}

SNAKEHEAD_RAISES SNAKEHEAD_INLINE double fmod(double x, double y)
{
    expect_clear();
    if (std::isinf(y) && std::isfinite(x))   // fmod(x, ±inf) is x for a finite x
        return x;
    const double r = std::fmod(x, y);
    if (std::isnan(r) && !std::isnan(x) && !std::isnan(y)) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "math domain error"), 0.0;
    return r;
}

// CPython's math_2 with m_remainder: a nan from numbers is a domain error
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double remainder(double x, double y)
{
    expect_clear();
    const double r = std::remainder(x, y);
    if (std::isnan(r) && !std::isnan(x) && !std::isnan(y)) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "math domain error"), 0.0;
    return r;
}

// CPython's math_pow: IEEE's special values directly, finite ** finite through libm
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double pow(double x, double y)
{
    expect_clear();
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
    const double r = library_pow(x, y);
    if (!std::isfinite(r)) [[unlikely]] {
        // a nan: a negative number to a non-integer power; an infinity: zero to a negative power
        // (a domain error), or an overflow
        if (std::isnan(r) || x == 0.0)
            return raise_kind(FaultKind::ValueError, "math domain error"), 0.0;
        return raise_kind(FaultKind::OverflowError, "math range error"), 0.0;
    }
    return r;
}

SNAKEHEAD_RAISES SNAKEHEAD_INLINE double fma(double x, double y, double z)
{
    expect_clear();
    const double r = std::fma(x, y, z);
    if (!std::isfinite(r)) [[unlikely]] {
        if (std::isnan(r)) {
            if (!std::isnan(x) && !std::isnan(y) && !std::isnan(z))
                return raise_kind(FaultKind::ValueError, "invalid operation in fma"), 0.0;
        }
        else if (std::isfinite(x) && std::isfinite(y) && std::isfinite(z))
            return raise_kind(FaultKind::OverflowError, "overflow in fma"), 0.0;
    }
    return r;
}

SNAKEHEAD_RAISES SNAKEHEAD_INLINE double ldexp(double x, Int i)
{
    expect_clear();
    const std::int64_t e = i.clamped();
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
        return raise_kind(FaultKind::OverflowError, "math range error"), 0.0;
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
SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int floor(double x) { return detail::whole(std::floor(x)); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int ceil(double x) { return detail::whole(std::ceil(x)); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int trunc(double x) { return detail::whole(std::trunc(x)); }

// (of its bits: MSVC's optimiser, inlining this before a range check of the same x, was seen to answer false for a nan,
// with std::isnan as with x != x)
inline bool isnan(double x) { return (std::bit_cast<std::uint64_t>(x) << 1) > (std::uint64_t{0x7ff0000000000000} << 1); }
inline bool isinf(double x) { return std::isinf(x); }
inline bool isfinite(double x) { return std::isfinite(x); }

inline double nextafter(double x, double y) { return std::nextafter(x, y); }

// nextafter(x, y, steps=n): CPython's, on the floats' bits
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double nextafter_steps(double x, double y, Int steps)
{
    expect_clear();
    if (steps.sign() < 0) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "steps must be a non-negative integer"), 0.0;
    return detail::nextafter_steps(x, y, static_cast<std::uint64_t>(steps.clamped()));
}

double ulp(double x);

// hypot() and dist(): the Euclidean norm of the absolute values [v], [max] the largest of them,
// CPython's vector_norm (an accurate sum of squares)
double vector_norm(const snakehead::list<double>& v, double max, bool found_nan);

// hypot() of two and of three coordinates: the same vector_norm, with no list made
double hypot2(double x, double y);
double hypot3(double x, double y, double z);

}  // namespace snakehead::math

SNAKEHEAD_EXPORT namespace snakehead::random {

void seed(Int n);   // random.seed(n) for an int n
double random();             // random.random()
Int word();                  // the generator's next 32 bits (getrandbits, stdlib/random.py)
Int entropy();               // a seed no other call of the run has given (seed() and Random() without one)

}  // namespace snakehead::random

SNAKEHEAD_EXPORT namespace snakehead::decimal {

Int thread_number();         // a number of the calling thread's own, given to no other (getcontext())
str product(const str& a, const str& b);   // of two numbers written in decimal digits alone, without zeros in front

}  // namespace snakehead::decimal

// pickle's functions (stdlib/_snakehead_pickle.py), of the classes that register_pickled filed
SNAKEHEAD_EXPORT namespace snakehead::pickle {

Any classes();               // the types, a list
Any blank(const Any& type);  // an object of the class with no field set, or None where none can be made
// [what the class is ("object", "namedtuple", "slots", "exception", "frozen": a frozen dataclass, "value": one of numbers, held by value), its special methods' and __slots__' names and its
// properties', each of these after a "=", in one str,
// its module and its bases' in another, then of each field, a base's first, its name and whether every object has it]; None of another type
Any facts(const Any& type);
// dumps() of protocol 4 or 5 of a value of the plain built-in types alone, and [the value] of loads() of such a stream: at
// once. None: another value, another stream or one with a fault, which stdlib/pickle.py does itself
Any plain_dumps(const Any& v, const Int& protocol, const str& modules);
Any plain_loads(const bytes& data, const str& modules);

}  // namespace snakehead::pickle

// importlib.import_module and sys.path in a program that holds the register VM: defined there (runtime/vm/loading.inc)
SNAKEHEAD_EXPORT namespace snakehead::loading {

Any import_module(const str& name);
// ... what the imports of a compiled module that is loaded are (stdlib/_snakehead_load.py; docs/design/loading.md, 4)
Any import_first(const str& name);
Any import_from(const str& module, const str& name);
void star(const str& module, const str& taken);
bool star_has(const str& module, const str& name);
list<str> search_path();
void provide(const str& name, const str& names, const Any& get, const Any& set);   // a module of the program's (stdlib/importlib.py)
// ... and the classes that a loaded module may derive from (runtime/vm/derived.inc)
void derivable(const str& module, const str& facts, const Any& get);
Any over(const Any& self, const str& name);
Any over_value(const Any& self, const str& name, const Any& value);
str plain_repr(const Any& self);
inline void keep(const Any&) {}
void note_refused(std::string_view why);   // something that CPython does was refused, by the exception that is raised now
void note_hint(std::string_view type, std::string_view got);   // ... a value of another type than a hint of the program's says
str refused();                             // the first of them since the last call; "": none (`snakehead test`)
void standard(const str& names, const str& refused);   // the standard modules that the program gives beside its own, and those that it refuses

}  // namespace snakehead::loading

// struct (snakehead/stdlib/struct.py): the typed reads and writes of one item of a format. The
// offsets are checked before (once for a whole format, by the module), so these check nothing but
// a float too large for its format.
SNAKEHEAD_EXPORT namespace snakehead::structs {

// What a format is read from: the bytearray itself, or a copy where another thread may change it,
// so that the bounds tested once hold for every read (T7), and the items are of one moment.
template <class Buffer>   // (a bytearray, an array)
SNAKEHEAD_INLINE Buffer snapshot(const Buffer& b) { return b.stable(); }
// an array's length in bytes
SNAKEHEAD_INLINE Int byte_length(ByteView b) { return Int(static_cast<std::int64_t>(b.size)); }

// A place in a buffer, checked before: a machine integer stays one
struct At {
    std::int64_t v;
    SNAKEHEAD_INLINE At(std::int64_t at) : v(at) {}
    SNAKEHEAD_INLINE At(int at) : v(at) {}
    SNAKEHEAD_INLINE At(Int at) : v(at.value()) {}
    SNAKEHEAD_INLINE std::int64_t value() const { return v; }
};

// the size bytes at `at`, least significant first where little
SNAKEHEAD_INLINE std::uint64_t load(ByteView b, At at, Int size, bool little)
{
    const unsigned char* p = b.data + at.value();
    const std::int64_t n = size.value();
    std::uint64_t v = 0;
    // (one load, where the size is a constant: a loop of bytes is not vectorised)
    if (std::endian::native == std::endian::little && little && (n == 4 || n == 8)) {
        if (n == 8) {
            std::memcpy(&v, p, 8);
        } else {
            std::uint32_t w;
            std::memcpy(&w, p, 4);
            v = w;
        }
        return v;
    }
    for (std::int64_t i = 0; i < n; ++i)
        v |= static_cast<std::uint64_t>(p[little ? i : n - 1 - i]) << (8 * i);
    return v;
}

SNAKEHEAD_INLINE Int read_uint(ByteView b, At at, Int size, bool little)
{
    return Int::from_u64(load(b, at, size, little));
}

SNAKEHEAD_INLINE Int read_int(ByteView b, At at, Int size, bool little)
{
    const int shift = 64 - 8 * static_cast<int>(size.value());
    return Int::fit(static_cast<std::int64_t>(load(b, at, size, little) << shift) >> shift);
}

SNAKEHEAD_INLINE bool read_bool(ByteView b, At at) { return b.data[at.value()] != 0; }

SNAKEHEAD_INLINE double read_float(ByteView b, At at, Int size, bool little)
{
    const std::uint64_t v = load(b, at, size, little);
    if (size == Int(8)) {
        double d;
        std::memcpy(&d, &v, 8);
        return d;
    }
    if (size == Int(4)) {
        const auto w = static_cast<std::uint32_t>(v);
        float f;
        std::memcpy(&f, &w, 4);
        return static_cast<double>(f);
    }
    // binary16
    const int exponent = static_cast<int>((v >> 10) & 31);
    const double mantissa = static_cast<double>(v & 1023);
    double x;
    if (exponent == 0)
        x = std::ldexp(mantissa, -24);
    else if (exponent == 31)
        x = mantissa == 0 ? HUGE_VAL : std::numeric_limits<double>::quiet_NaN();
    else
        x = std::ldexp(1024 + mantissa, exponent - 25);
    return (v & 0x8000) != 0 ? -x : x;
}

// n bytes from `at` ('s', 'c')
SNAKEHEAD_INLINE bytes read_bytes(ByteView b, At at, Int n)
{
    return bytes(std::string_view(reinterpret_cast<const char*>(b.data) + at.value(), static_cast<std::size_t>(n.value())));
}

// 'p': a length byte, then at most n - 1 bytes
SNAKEHEAD_INLINE bytes read_pascal(ByteView b, At at, Int n)
{
    if (n == Int(0))
        return bytes(std::string_view());
    std::int64_t length = b.data[at.value()];
    if (length > n.value() - 1)
        length = n.value() - 1;
    return read_bytes(b, at.value() + 1, Int(length));
}

// n bytes to `at` of a bytearray or of an array's own bytes, in one write under its lock. (The place was checked
// before: only another thread can have made the buffer shorter since.)
template <class Out>
SNAKEHEAD_INLINE void put(const Out& out, std::int64_t at, const unsigned char* from, std::int64_t n)
{
    if (n == 0)
        return;
    bool there = false;
    {
        const LockedWrite hold(out.object());
        auto& items = out.object()->items;
        there = static_cast<std::uint64_t>(at) + static_cast<std::uint64_t>(n) <= items.size();
        if (there) [[likely]]
            std::memcpy(items.begin() + at, from, static_cast<std::size_t>(n));
    }
    if (!there) [[unlikely]]
        raise_kind(FaultKind::IndexError, "the buffer became shorter while it was packed");
}

template <class Out>
SNAKEHEAD_INLINE void store(const Out& out, At at, Int size, bool little, std::uint64_t v)
{
    const std::int64_t n = size.value();
    unsigned char raw[8];
    for (std::int64_t i = 0; i < n; ++i)
        raw[little ? i : n - 1 - i] = static_cast<unsigned char>(v >> (8 * i));
    put(out, at.value(), raw, n);
}

// an int already known to fit: its low size bytes (two's complement). Allocates nothing, for a 'Q' of 2**63 and
// more neither (Shadow.no_room says so).
template <class Out>
SNAKEHEAD_INLINE void write_int(const Out& out, At at, Int size, bool little, Int value)
{
    store(out, at, size, little, value.low_bits());
}

template <class Out>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE void write_float(const Out& out, At at, Int size, bool little, double x)
{
    expect_clear();
    std::uint64_t bits = 0;
    if (size == Int(8)) {
        std::memcpy(&bits, &x, 8);
    } else if (size == Int(4)) {
        if (std::isfinite(x) && std::fabs(x) >= 0x1.ffffffp127)
            return raise_kind(FaultKind::OverflowError, "float too large to pack with f format");
        const auto f = static_cast<float>(x);
        std::uint32_t w;
        std::memcpy(&w, &f, 4);
        bits = w;
    } else {
        bits = std::signbit(x) ? 0x8000U : 0U;
        double m = std::fabs(x);
        if (std::isnan(x)) {
            bits |= 0x7e00U;
        } else if (std::isinf(x)) {
            bits |= 0x7c00U;
        } else if (m != 0) {
            int e = 0;
            m = std::frexp(m, &e) * 2;
            e -= 1;
            if (e < -25) {
                m = 0;
                e = 0;
            } else if (e < -14) {
                m = std::ldexp(m, 14 + e);
                e = 0;
            } else {
                e += 15;
                m -= 1;
            }
            auto fraction = static_cast<std::uint64_t>(std::nearbyint(m * 1024));
            if (fraction == 1024) {
                fraction = 0;
                ++e;
            }
            if (e >= 31)
                return raise_kind(FaultKind::OverflowError, "float too large to pack with e format");
            bits |= (static_cast<std::uint64_t>(e) << 10) | fraction;
        }
    }
    store(out, at, size, little, bits);
}

// at most n bytes of value, the rest of the n zero ('s'; value empty: pad bytes)
template <class Out>
SNAKEHEAD_INLINE void write_bytes(const Out& out, At at, Int n, ByteView value)
{
    static constexpr unsigned char zeros[64] = {};
    const std::int64_t given = std::min(n.value(), static_cast<std::int64_t>(value.size));
    put(out, at.value(), value.data, given);
    for (std::int64_t i = given; i < n.value(); i += 64)
        put(out, at.value() + i, zeros, std::min<std::int64_t>(64, n.value() - i));
}

template <class Out>
SNAKEHEAD_INLINE void write_pascal(const Out& out, At at, Int n, ByteView value)
{
    if (n == Int(0))
        return;
    std::int64_t length = static_cast<std::int64_t>(value.size);
    if (length > n.value() - 1)
        length = n.value() - 1;
    write_bytes(out, at.value() + 1, n - Int(1), value);
    const auto count = static_cast<unsigned char>(length > 255 ? 255 : length);
    put(out, at.value(), &count, 1);
}

// the sizes of the native types that differ between platforms ('l', 'L'; 'n', 'N', 'P')
SNAKEHEAD_INLINE Int native_long() { return Int(static_cast<std::int64_t>(sizeof(long))); }
SNAKEHEAD_INLINE Int native_pointer() { return Int(static_cast<std::int64_t>(sizeof(void*))); }

// A value of dynamic code as pack() takes it: an object of a program's class as what its __index__() (kind 0),
// its __float__() or __index__() (1) or bool() of it (2) gives; other values as they are, but for bool(), which
// is of any; the name of its type (3). In a program without dynamic code no object comes here.
SNAKEHEAD_RAISES Any number(const Any& value, Int kind);
extern Any (*number_of_object)(const Any& value, std::int64_t kind);   // (dynamic.cpp's, where the program has dynamic code)

}  // namespace snakehead::structs

// memoryview (snakehead/stdlib/snakehead_memoryview.py): one byte of the part [start, stop) of a bytes, or of a
// bytearray, which the view follows: what is there now counts. An index below zero counts from the end.
SNAKEHEAD_EXPORT namespace snakehead::views {

// Where the index is in the bytes, or -1. A part's start is at most its stop, and neither is below zero.
SNAKEHEAD_INLINE std::int64_t place(std::int64_t start, std::int64_t stop, Int index)
{
    if (!index.is_small()) [[unlikely]]
        return -1;
    const std::int64_t n = stop > start ? stop - start : 0;
    const std::int64_t i = index.value() < 0 ? index.value() + n : index.value();
    return static_cast<std::uint64_t>(i) < static_cast<std::uint64_t>(n) ? start + i : -1;
}
// Where a view's bytes are: in `fixed`, in `data`, or at addresses outside the heap (a mapped file), which start and stop
// are then
enum : std::int64_t { in_fixed = 0, in_data = 1, at_address = 2 };
SNAKEHEAD_INLINE unsigned char* address(std::int64_t at) { return reinterpret_cast<unsigned char*>(static_cast<std::uintptr_t>(at)); }

SNAKEHEAD_INLINE Int item(const bytes& fixed, const bytearray& data, structs::At where, structs::At start, structs::At stop, Int index)
{
    if (where.value() != in_data) {
        const std::int64_t at = place(start.value(), stop.value(), index);
        if (at < 0)
            return Int(-1);
        return where.value() == in_fixed ? fixed.unchecked(at) : Int(static_cast<std::int64_t>(*address(at)));
    }
    const std::int64_t at = place(start.value(), std::min(stop.value(), data.size().value()), index);
    return at < 0 ? Int(-1) : Int(data.at_or_none(at));
}
SNAKEHEAD_INLINE bool store(const bytearray& data, structs::At where, structs::At start, structs::At stop, Int index, Int value)
{
    if (where.value() == at_address) {
        const std::int64_t at = place(start.value(), stop.value(), index);
        if (at >= 0)
            *address(at) = static_cast<unsigned char>(value.value());
        return at >= 0;
    }
    const std::int64_t at = place(start.value(), std::min(stop.value(), data.size().value()), index);
    return at >= 0 && data.set_if_there(at, static_cast<std::uint8_t>(value.value()));
}

// The items of a cast view: words of this machine's order. Their kind is their size, 1, 2, 4 or 8, below zero for a
// signed one. `use` is called with a word of the size, and with the type that the item has.
template <class F>
SNAKEHEAD_INLINE auto of_kind(std::int64_t kind, F use)
{
    switch (kind) {
    case -1: return use(std::int8_t{});
    case 2: return use(std::uint16_t{});
    case -2: return use(std::int16_t{});
    case 4: return use(std::uint32_t{});
    case -4: return use(std::int32_t{});
    case 8: return use(std::uint64_t{});
    case -8: return use(std::int64_t{});
    default: return use(std::uint8_t{});
    }
}

// -1 also where the index is outside, and `there` is false then
SNAKEHEAD_INLINE Int word_if_there(const bytes& fixed, const bytearray& data, structs::At where, structs::At start, structs::At stop, structs::At kind, Int index, bool& there)
{
    there = false;
    return of_kind(kind.value(), [&](auto w) -> Int {
        constexpr std::int64_t size = sizeof w;
        const std::int64_t end = where.value() == in_data ? std::min(stop.value(), data.size().value()) : stop.value();
        const std::int64_t i = place(0, (end - start.value()) / size, index);
        if (i < 0)
            return Int(-1);
        const std::int64_t at = start.value() + i * size;
        unsigned char raw[size];
        if (where.value() == in_fixed)
            std::memcpy(raw, ByteView(fixed).data + at, size);
        else if (where.value() == at_address)
            std::memcpy(raw, address(at), size);
        else if (!data.template load_if_there<size>(at, raw)) [[unlikely]]
            return Int(-1);
        there = true;
        std::memcpy(&w, raw, size);
        if constexpr (std::is_unsigned_v<decltype(w)>)
            return Int::from_u64(w);
        else
            return Int::fit(static_cast<std::int64_t>(w));
    });
}
SNAKEHEAD_INLINE Int word(const bytes& fixed, const bytearray& data, structs::At where, structs::At start, structs::At stop, structs::At kind, Int index)
{
    bool there;
    return word_if_there(fixed, data, where, start, stop, kind, index, there);
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int word_there(const bytes& fixed, const bytearray& data, structs::At where, structs::At start, structs::At stop, structs::At kind, Int index)
{
    expect_clear();
    bool there;
    const Int x = word_if_there(fixed, data, where, start, stop, kind, index, there);
    if (!there) [[unlikely]]
        raise_kind(FaultKind::IndexError, "index out of bounds on dimension 1");
    return x;
}

// A value that fits the kind
SNAKEHEAD_INLINE bool store_word(const bytearray& data, structs::At where, structs::At start, structs::At stop, structs::At kind, Int index, Int value)
{
    return of_kind(kind.value(), [&](auto w) -> bool {
        constexpr std::int64_t size = sizeof w;
        const std::int64_t end = where.value() == at_address ? stop.value() : std::min(stop.value(), data.size().value());
        const std::int64_t i = place(0, (end - start.value()) / size, index);
        if (i < 0)
            return false;
        w = static_cast<decltype(w)>(value.low_bits());
        unsigned char raw[size];
        std::memcpy(raw, &w, size);
        if (where.value() == at_address) {
            std::memcpy(address(start.value() + i * size), raw, size);
            return true;
        }
        return data.template store_if_there<size>(start.value() + i * size, raw);
    });
}

// The n bytes at an address, and a bytes put there
SNAKEHEAD_INLINE bytes copied(structs::At at, structs::At n)
{
    return bytes(std::string_view(reinterpret_cast<const char*>(address(at.value())), static_cast<std::size_t>(n.value())));
}
SNAKEHEAD_INLINE void put(structs::At at, const bytes& from)
{
    const ByteView b(from);
    if (b.size != 0)
        std::memcpy(address(at.value()), b.data, b.size);
}
// ... and into the bytearray that a view follows, at `at`: false where it has not so many bytes there (now)
bool put_into(const bytearray& data, structs::At at, const bytes& from);
// Waits until no other thread is in item(), store(), word() or store_word() of memory that no view shows any more.
// False: a request to interrupt came first
bool wait_for_readers();
// The first n bytes of `from` (which no other thread has), to where a view writes them: at an address, or into its
// bytearray. False where there are not so many bytes
bool fill_from(const bytearray& data, structs::At where, structs::At at, const bytearray& from, structs::At n);
// Of several threads that release one view, true for one: `live` holds a byte, 1 until then. (Atomic with threads = "racy"
// too: what is counted wrongly would be unmapped under a view.)
bool last_use(const bytearray& live);

}  // namespace snakehead::views

// time (snakehead/stdlib/time.py declares these with @cpp): the monotonic clock (perf_counter and
// monotonic, as CPython's on Linux: one clock), the system clock, and sleep
SNAKEHEAD_EXPORT namespace snakehead::time {

double perf_counter();
Int perf_counter_ns();
double time();
Int time_ns();
// False when a request to interrupt (Ctrl+C) ended it before its time.
bool sleep_seconds(double seconds);

// The C library's local time at a POSIX time (snakehead/stdlib/datetime.py declares the two below
// with @cpp): how many seconds it is east of UTC there, and the zone's name. False where the C
// library has no local time for it.
bool local_offset_of(std::int64_t t, std::int64_t& offset);
str local_name_of(Int t);

SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int local_offset(Int t)
{
    expect_clear();
    std::int64_t offset = 0;
    if (t != Int(t.clamped()) || !local_offset_of(t.clamped(), offset)) [[unlikely]]
        return raise_kind(FaultKind::OverflowError, "timestamp out of range for platform time_t"), Int{};
    return Int(offset);
}

// time.sleep(secs) of a float: CPython's errors, in its order: a nan length, a length whose
// nanoseconds pass a 64-bit int (CPython's PyTime_t: about 292 years either way, infinities too),
// a negative length, pending. The OverflowError's text is CPython's (3.14, Linux and Windows alike).
SNAKEHEAD_RAISES SNAKEHEAD_INLINE void sleep_float(double seconds)
{
    expect_clear();
    if (std::isnan(seconds)) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "Invalid value NaN (not a number)");
    const double ns = seconds * 1e9;
    if (!(ns >= -9223372036854775808.0 && ns < 9223372036854775808.0)) [[unlikely]]
        return raise_kind(FaultKind::OverflowError, "timestamp out of range for platform time_t");
    if (seconds < 0.0) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "sleep length must be non-negative");
    if (!sleep_seconds(seconds)) [[unlikely]]
        (void)detail::safepoint_slow();   // KeyboardInterrupt
}

// time.sleep(secs) of an int: not through a float, whose text for an overflow differs. A count
// of seconds whose nanoseconds pass a 64-bit int (past 9223372036 either way) is CPython's
// OverflowError for an int, then a negative length is its ValueError.
SNAKEHEAD_RAISES SNAKEHEAD_INLINE void sleep_int(Int seconds)
{
    expect_clear();
    const std::int64_t s = seconds.clamped();
    if (s > 9223372036 || s < -9223372036) [[unlikely]]
        return raise_kind(FaultKind::OverflowError, "timestamp too large to convert to C PyTime_t");
    if (s < 0) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "sleep length must be non-negative");
    if (!sleep_seconds(static_cast<double>(s))) [[unlikely]]
        (void)detail::safepoint_slow();   // KeyboardInterrupt
}

// time.sleep(secs), declared `secs: int | float`, which lowers to std::variant<double, Int>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE void sleep(const std::variant<double, Int>& seconds)
{
    if (std::holds_alternative<Int>(seconds))
        sleep_int(std::get<Int>(seconds));
    else
        sleep_float(std::get<double>(seconds));
}

}  // namespace snakehead::time

SNAKEHEAD_EXPORT namespace snakehead {

// snakehead.third_party_notices(): the text of THIRD-PARTY-NOTICES.txt, which snakehead build
// writes beside every program (the runtime's and the standard modules' notices, which
// tools/notices.py puts into src/notices.cpp), followed by what the program's hosts
// added with add_third_party_notices (an engine's own, before main runs), for a credits screen.
str third_party_notices();
void add_third_party_notices(const char* text);

}  // namespace snakehead

SNAKEHEAD_EXPORT namespace snakehead::sys {

extern snakehead::list<snakehead::str> argv;

// sys.setrecursionlimit(n) and sys.getrecursionlimit() (SPEC.md 4.3): the process's one limit, an
// upper bound, since the native stack may run out first. On WebAssembly a value past the default is
// kept for getrecursionlimit() and changes nothing.
SNAKEHEAD_RAISES void setrecursionlimit(Int n);
Int getrecursionlimit();
// The same at a depth of the caller's own count (the register VM's frames)
SNAKEHEAD_RAISES void set_limit_at(Int n, std::uint32_t depth);
}  // namespace snakehead::sys

SNAKEHEAD_EXPORT namespace snakehead {

// int(s): Python's syntax (surrounding whitespace, a sign, underscores between digits);
// ValueError otherwise, as CPython raises. A value beyond 64 bits is a ValueError too
// (SPEC.md 8.1 item 20): CPython gives the larger int. The errors are pending, the result 0.
namespace detail {
// int(s) of a value beyond 64 bits: a catchable ValueError, worded as CPython's conversion
// errors are (CPython gives the larger int; SPEC.md 8.1 item 20)
SNAKEHEAD_RAISES SNAKEHEAD_COLD inline void raise_int_too_big(const str& s)
{
    raise_built(FaultKind::ValueError, [&] {
        std::string message = word_bits == 32 ? "int() result does not fit in 32 bits (Snakehead's int is 32-bit here, SPEC.md 8.1): "
                                             : "int() result does not fit in 64 bits (Snakehead's int is 64-bit, SPEC.md 8.1): ";
        message += repr(s).view();
        return message;
    });
}
}  // namespace detail

SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int parse_int(const str& s)
{
    expect_clear();
    std::int64_t value = 0;
    const int status = detail::parse_int(s.view(), value);
    if (status == 1) [[unlikely]] {
        raise_built(FaultKind::ValueError, [&] {
            std::string message = "invalid literal for int() with base 10: ";
            message += repr(s).slice(0, 200).view();   // (CPython's %.200R)
            return message;
        });
        return 0;
    }
    if (status == 2 || !detail::word_holds(value)) [[unlikely]]
#if SNAKEHEAD_BIGINT
        return detail::parse_big(s.view(), 10);
#else
        return detail::raise_int_too_big(s), Int{};
#endif
    return Int(value);
}

// int(s, base): CPython's syntax for a base in 2..36, or 0 with a 0x/0o/0b prefix; ValueError
// otherwise, with CPython's messages; a value beyond 64 bits a ValueError, as for int(s).
SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int parse_int_base(const str& s, Int base)
{
    expect_clear();
    std::int64_t value = 0;
    const int status = detail::parse_int_base(s.view(), base < 0 || base > 36 ? -1 : static_cast<int>(base.value()), value);
    if (status == 1) [[unlikely]] {
        raise_built(FaultKind::ValueError, [&] {
            std::string message = "invalid literal for int() with base ";
            message += std::to_string(base.value());
            message += ": ";
            message += repr(s).slice(0, 200).view();   // (CPython's %.200R)
            return message;
        });
        return 0;
    }
    if (status == 2 || !detail::word_holds(value)) [[unlikely]]
#if SNAKEHEAD_BIGINT
        return detail::parse_big(s.view(), static_cast<int>(base.value()));
#else
        return detail::raise_int_too_big(s), Int{};
#endif
    if (status == 3) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "int() base must be >= 2 and <= 36, or 0"), Int{};
    return Int(value);
}

// int(f) for a float: toward zero; nan is a ValueError and an infinity an OverflowError, as
// CPython raises them (pending, the result 0); a value beyond 64 bits is a big int (with
// int = "native" an int's overflow, a fault).
SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int to_int(double f)
{
    expect_clear();
    if (!detail::word_holds(f)) [[unlikely]] {
        if (std::isnan(f))
            return raise_kind(FaultKind::ValueError, "cannot convert float NaN to integer"), Int{};
        if (std::isinf(f))
            return raise_kind(FaultKind::OverflowError, "cannot convert float infinity to integer"), Int{};
#if SNAKEHEAD_BIGINT
        return Int::of_word(bigint::from_double(f));
#else
        return raise_kind(FaultKind::OverflowError, snakehead::detail::float_past_int), Int{};
#endif
    }
    return Int(static_cast<std::int64_t>(f));
}

// The low 64 bits of the int floor(x), ceil(x), trunc(x) or round(x) gives, computed on the float: what
// i32(math.floor(x)) and the other widths take, with no big int made (Builtins.float_bits). Past 64
// bits a float is a multiple of 2**11 at least, so its remainder by 2**64 is exact.
namespace detail {
SNAKEHEAD_RAISES SNAKEHEAD_COLD std::int64_t whole_bits_past(double r);
SNAKEHEAD_RAISES SNAKEHEAD_INLINE std::int64_t whole_bits(double r)
{
    expect_clear();
    if (!(r >= -9223372036854775808.0 && r < 9223372036854775808.0)) [[unlikely]]
        return whole_bits_past(r);
    return static_cast<std::int64_t>(r);
}
}  // namespace detail
SNAKEHEAD_RAISES SNAKEHEAD_INLINE std::int64_t floor_bits(double x) { return detail::whole_bits(std::floor(x)); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE std::int64_t ceil_bits(double x) { return detail::whole_bits(std::ceil(x)); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE std::int64_t trunc_bits(double x) { return detail::whole_bits(x); }   // (the conversion truncates)
SNAKEHEAD_RAISES SNAKEHEAD_INLINE std::int64_t round_bits(double x) { return detail::whole_bits(std::nearbyint(x)); }

// abs(x) for a float
inline double abs(double x) { return std::fabs(x); }

// abs(x) for an int (with int = "native" the most negative int, whose negation does not fit, wraps
// to itself)
SNAKEHEAD_INLINE Int abs_int(Int x) { return x.sign() < 0 ? -x : x; }

// __file__ in a program built to be moved: NAME (with / between its parts) where the program's files
// are, beside its executable, in share/PROGRAM beside its bin/, or in an .app's Resources.
str program_file(const str& name);
// That directory, with a separator at its end, where it is another (the VM's: its image's).
void set_program_place(const char* dir);

// sys.platform
inline str sys_platform()
{
#if defined(_WIN32)
    return str("win32");
#elif defined(__APPLE__)
    return str("darwin");
#elif defined(__EMSCRIPTEN__)
    return str("emscripten");
#else
    return str("linux");
#endif
}

}  // namespace snakehead
