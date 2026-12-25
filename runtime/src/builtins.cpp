// SPDX-License-Identifier: MIT
// Snakehead runtime, built-in functions: round with ndigits, pow with a modulus, hash of a str.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#if defined(_MSC_VER) && !defined(__clang__)
#include <intrin.h>
#endif
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/builtins.hpp"
#include "snakehead/core/number.hpp"
#endif

namespace snakehead {

// -- round ---------------------------------------------------------------------------------

namespace detail {

double round_digits(double x, std::int64_t n)
{
    return std::isfinite(x) ? snk_float_round(x, n) : x;
}

std::int64_t round_int_digits(std::int64_t v, std::int64_t n)
{
    if (n >= 0)
        return v;
    if (n < -19)   // 10 ** 20 / 2 is beyond any int64: the nearest multiple is 0
        return 0;
    std::uint64_t p = 1;
    for (std::int64_t i = 0; i < -n; ++i)
        p *= 10;   // at most 10 ** 19, which fits in 64 unsigned bits
    const bool negative = v < 0;
    const std::uint64_t m = negative ? 0 - static_cast<std::uint64_t>(v) : static_cast<std::uint64_t>(v);
    std::uint64_t q = m / p;
    const std::uint64_t rest = m % p;
    if (rest > p - rest || (rest == p - rest && (q & 1) != 0))
        q += 1;
    // q * p modulo 2**64, its sign put back: the wrapped value of the exact result
    const std::uint64_t mag = q * p;
    return negative ? static_cast<std::int64_t>(0 - mag) : static_cast<std::int64_t>(mag);
}

}  // namespace detail

// -- pow -----------------------------------------------------------------------------------

namespace {

// a * b % m of values below m, without overflow
std::uint64_t mul_mod(std::uint64_t a, std::uint64_t b, std::uint64_t m)
{
#if defined(__SIZEOF_INT128__) && !defined(_WIN32)
    return static_cast<std::uint64_t>(static_cast<unsigned __int128>(a) * b % m);
#else
    // by doubling (Windows has no 128-bit division in clang's runtime there, nor in MSVC)
    std::uint64_t r = 0;
    while (b != 0) {
        if (b & 1)
            r = r >= m - a ? r - (m - a) : r + a;
        b >>= 1;
        if (b != 0)
            a = a >= m - a ? a - (m - a) : a + a;
    }
    return r;
#endif
}

// a's inverse modulo m (m > 1), or 0 when they share a factor
std::uint64_t inverse_mod(std::uint64_t a, std::uint64_t m)
{
    // the extended Euclid algorithm on unsigned values: t and new_t kept modulo m
    std::uint64_t r0 = m, r1 = a, t0 = 0, t1 = 1;
    while (r1 != 0) {
        const std::uint64_t q = r0 / r1;
        const std::uint64_t r2 = r0 - q * r1;
        r0 = r1;
        r1 = r2;
        // t2 = t0 - q * t1 (mod m)
        const std::uint64_t qt = mul_mod(q % m, t1, m);
        const std::uint64_t t2 = t0 >= qt ? t0 - qt : t0 + (m - qt);
        t0 = t1;
        t1 = t2;
    }
    return r0 == 1 ? t0 : 0;
}

}  // namespace

namespace detail {

bool pow_mod(std::int64_t base, std::int64_t exp, std::int64_t mod, std::int64_t& out)
{
    const bool negative_mod = mod < 0;
    const std::uint64_t m = negative_mod ? 0 - static_cast<std::uint64_t>(mod) : static_cast<std::uint64_t>(mod);
    // base modulo m, in [0, m)
    std::uint64_t b;
    if (base >= 0)
        b = static_cast<std::uint64_t>(base) % m;
    else {
        const std::uint64_t r = (0 - static_cast<std::uint64_t>(base)) % m;
        b = r == 0 ? 0 : m - r;
    }
    std::uint64_t e;
    if (exp < 0) {
        const std::uint64_t inv = m == 1 ? 0 : inverse_mod(b, m);
        if (m != 1 && inv == 0)
            return false;
        b = inv;
        e = 0 - static_cast<std::uint64_t>(exp);
    } else {
        e = static_cast<std::uint64_t>(exp);
    }
    std::uint64_t result = 1 % m;
    while (e > 0) {
        if (e & 1)
            result = mul_mod(result, b, m);
        e >>= 1;
        if (e > 0)
            b = mul_mod(b, b, m);
    }
    // the sign of the modulus, as CPython gives it
    out = negative_mod && result != 0 ? -static_cast<std::int64_t>(m - result) : static_cast<std::int64_t>(result);
    return true;
}

}  // namespace detail

// -- hash ----------------------------------------------------------------------------------

// _Py_HashDouble (Python/pyhash.c) on a 32-bit machine: the exact value modulo 2**31 - 1. (On a 64-bit one:
// snk_hash_double.)
int detail::hash_double_32(double v)
{
    constexpr std::uint32_t modulus = 0x7fffffff;
    if (std::isinf(v))
        return v > 0 ? 314159 : -314159;
    if (std::isnan(v))
        return static_cast<int>(snk_hash_double(v));   // (by its bits)
    int e;
    double m = std::frexp(std::fabs(v), &e);
    std::uint32_t x = 0;
    while (m != 0.0) {
        x = ((x << 28) & modulus) | x >> 3;
        m *= 268435456.0;   // 2 ** 28
        e -= 28;
        const auto y = static_cast<std::uint32_t>(m);
        m -= y;
        x += y;
        if (x >= modulus)
            x -= modulus;
    }
    e = e >= 0 ? e % 31 : 30 - (-1 - e) % 31;
    x = ((x << e) & modulus) | x >> (31 - e);
    const int h = v < 0 ? -static_cast<int>(x) : static_cast<int>(x);
    return h == -1 ? -2 : h;
}

std::int64_t detail::hash_text(const str& s)
{
    StrObject* const o = s.object();
    if (o == nullptr)
        return snk_hash_text("", 0);
    if (const std::int64_t h = o->kept_hash(); h != 0)
        return h;
    const std::int64_t h = snk_hash_text(o->data(), o->size);
    o->keep_hash(h);
    return h;
}

Int hash_str(const str& s) { return detail::hash_seen(detail::hash_text(s)); }

#if SNAKEHEAD_BIGINT
namespace detail {

namespace {

// (the generated code never asks for this: such a loop is a RangeLoop, or tests range_cut)
[[noreturn]] void range_past_64() { fatal(Fatal::host_contract, "a range() whose values pass 64 bits, counted in 64"); }

}  // namespace

void range_bounds_big(Int from, Int to, std::int64_t step, std::int64_t& a, std::int64_t& b, Int* base, bool* cut)
{
    const bool empty = step > 0 ? !(from < to) : !(to < from);
    if (empty) {
        a = b = 0;
        return;
    }
    const std::int64_t edge = step > 0 ? INT64_MAX : INT64_MIN;
    std::int64_t f = 0, t = 0;
    if (bigint::to_i64(from.word(), f)) {
        if (bigint::to_i64(to.word(), t)) {
            a = f;
            b = t;
            return;
        }
        // the stop past 64 bits, the counter the variable: the loop runs as a RangeLoop
        // (lstmt.ml lfor_range), or in a generator to the edge, where its condition faults
        // (range_cut)
        if (base == nullptr && cut != nullptr) {
            a = f;
            b = edge;
            *cut = true;
            return;
        }
    }
    // a counter that is the variable itself, with a start past 64 bits: the loop runs as a
    // RangeLoop (*cut)
    if (base == nullptr && cut != nullptr) {
        a = b = 0;
        *cut = true;
        return;
    }
    // values past 64 bits: counted from the start, as the base
    if (base == nullptr)
        range_past_64();
    const Int s(step);
    const Int count = step > 0 ? floordiv(to - from + s - Int(1), s) : floordiv(from - to - s - Int(1), -s);
    const Int end = count * s;
    *base = from;
    a = 0;
    if (!bigint::to_i64(end.word(), b))
        b = edge;
}

Int range_last_big(Int start, Int stop, Int step)
{
    const bool up = step > Int(0);
    if (up ? !(start < stop) : !(stop < start))
        return start - step;
    return start + floordiv(up ? stop - start - Int(1) : start - stop - Int(1), up ? step : -step) * step;
}

bool range_past_big(Int start, Int stop, Int step)
{
    std::int64_t v = 0;
    std::uint64_t n = 0;
    return !bigint::to_i64(start.word(), v) || !bigint::to_i64(range_last_big(start, stop, step).word(), v)
           || !bigint::to_u64((stop - start).word(), n) && !bigint::to_u64((start - stop).word(), n);
}

void range_reversed_big(Int start, Int stop, Int step, std::int64_t& last, std::uint64_t& count)
{
    const bool up = step > Int(0);
    if (up ? !(start < stop) : !(stop < start)) {
        last = 0;
        count = 0;
        return;
    }
    // the last value: start + (|stop - start| - 1) // |step| * step, exactly
    const Int span = up ? stop - start : start - stop;
    const Int mag = up ? step : -step;
    const Int k = floordiv(span - Int(1), mag);
    const Int l = start + k * step;
    std::int64_t s64 = 0, l64 = 0;
    std::uint64_t n = 0;
    if (!bigint::to_i64(start.word(), s64) || !bigint::to_i64(l.word(), l64) || !bigint::to_u64((k + Int(1)).word(), n))
        range_past_64();
    last = l64;
    count = n;
}

}  // namespace detail

void raise_range_cut()
{
    raise_kind(FaultKind::OverflowError, "a range() whose values pass 64 bits, in a for loop whose counter is a 64-bit integer");
}
#endif

}  // namespace snakehead
