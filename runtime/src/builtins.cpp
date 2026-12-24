// SPDX-License-Identifier: MIT AND PSF-2.0
// Snakehead runtime, built-in functions: round with ndigits, pow with a modulus, hash.
//
// hash_double and siphash13 are adapted from CPython 3.14's Python/pyhash.c (_Py_HashDouble,
// siphash13): Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the
// PSF License Agreement, with the rest of CPython's LICENSE (snakehead/runtime/LICENSE-CPYTHON).
// Changes: C++, the constants spelled out, a nan left to the caller, the rounds as lambdas and
// the tail read bytewise (little-endian on every host). siphash13 also keeps the MIT notice of
// the SipHash code CPython's is based on (beside it, below).
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <charconv>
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
#endif
#include "float_text.hpp"

namespace snakehead {

// -- round ---------------------------------------------------------------------------------

namespace detail {

double round_digits(double x, std::int64_t n)
{
    // CPython's limits (Objects/floatobject.c): past them the answer is x, or a zero
    if (!std::isfinite(x) || x == 0.0 || n > 323)
        return x;
    if (n < -308)
        return 0.0 * x;
    // x's exact decimal expansion: a double has at most 1074 digits after the point
    char buf[1500];
    const char* const end = detail::float_chars(buf, buf + sizeof buf, std::fabs(x), std::chars_format::fixed, 1074);
    std::string digits;
    std::int64_t point = 0;
    for (const char* p = buf; p < end; ++p) {
        if (*p == '.')
            point = static_cast<std::int64_t>(digits.size());
        else
            digits += *p;
    }
    // keep the digits before position point + n; round half to even on the rest
    const std::int64_t keep = point + n;
    std::string kept;
    if (keep > 0)
        kept = digits.substr(0, static_cast<std::size_t>(keep));
    if (keep >= 0 && keep < static_cast<std::int64_t>(digits.size())) {
        const char first = digits[static_cast<std::size_t>(keep)];
        bool tail = false;
        for (std::size_t i = static_cast<std::size_t>(keep) + 1; i < digits.size() && !tail; ++i)
            tail = digits[i] != '0';
        const bool odd = !kept.empty() && ((kept.back() - '0') & 1) != 0;
        if (first > '5' || (first == '5' && (tail || odd))) {
            // add one in the last kept place
            std::size_t i = kept.size();
            while (i > 0 && kept[i - 1] == '9') {
                kept[i - 1] = '0';
                --i;
            }
            if (i == 0)
                kept.insert(kept.begin(), '1');
            else
                kept[i - 1] += 1;
        }
    }
    if (kept.empty())
        kept = "0";
    // kept * 10 ** -n, read back correctly rounded
    std::string text = kept + "e" + std::to_string(-n);
    const double value = std::strtod(text.c_str(), nullptr);   // an infinity beyond double
    return std::copysign(value, x);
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

namespace {

constexpr std::uint64_t hash_modulus = (std::uint64_t(1) << 61) - 1;

std::int64_t finish(std::int64_t h) { return h == -1 ? -2 : h; }

// SipHash-1-3 (Python/pyhash.c), little-endian. CPython's siphash13 is based on csiphash,
// whose notice, as CPython keeps it, is:
/*
 <MIT License>
 Copyright (c) 2013  Marek Majkowski <marek@popcount.org>

 Permission is hereby granted, free of charge, to any person obtaining a copy
 of this software and associated documentation files (the "Software"), to deal
 in the Software without restriction, including without limitation the rights
 to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 copies of the Software, and to permit persons to whom the Software is
 furnished to do so, subject to the following conditions:

 The above copyright notice and this permission notice shall be included in
 all copies or substantial portions of the Software.

 THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
 THE SOFTWARE.
 </MIT License>

 Original location:
    https://github.com/majek/csiphash/
*/
inline std::uint64_t rotl(std::uint64_t x, int b) { return (x << b) | (x >> (64 - b)); }

std::uint64_t siphash13(std::uint64_t k0, std::uint64_t k1, const unsigned char* in, std::size_t size)
{
    std::uint64_t b = static_cast<std::uint64_t>(size) << 56;
    std::uint64_t v0 = k0 ^ 0x736f6d6570736575ULL;
    std::uint64_t v1 = k1 ^ 0x646f72616e646f6dULL;
    std::uint64_t v2 = k0 ^ 0x6c7967656e657261ULL;
    std::uint64_t v3 = k1 ^ 0x7465646279746573ULL;
    auto half = [](std::uint64_t& a, std::uint64_t& bb, std::uint64_t& c, std::uint64_t& d, int s, int t) {
        a += bb;
        c += d;
        bb = rotl(bb, s) ^ a;
        d = rotl(d, t) ^ c;
        a = rotl(a, 32);
    };
    auto round = [&]() {
        half(v0, v1, v2, v3, 13, 16);
        half(v2, v1, v0, v3, 17, 21);
    };
    while (size >= 8) {
        std::uint64_t mi = 0;
        for (int i = 0; i < 8; ++i)
            mi |= static_cast<std::uint64_t>(in[i]) << (8 * i);
        in += 8;
        size -= 8;
        v3 ^= mi;
        round();
        v0 ^= mi;
    }
    std::uint64_t t = 0;
    for (std::size_t i = 0; i < size; ++i)
        t |= static_cast<std::uint64_t>(in[i]) << (8 * i);
    b |= t;
    v3 ^= b;
    round();
    v0 ^= b;
    v2 ^= 0xff;
    round();
    round();
    round();
    return (v0 ^ v1) ^ (v2 ^ v3);
}

// _Py_HashDouble (Python/pyhash.c): the exact value modulo 2 ** Bits - 1 (61, or 31 on a 32-bit machine)
template <int Bits>
std::int64_t hash_double_mod(double v)
{
    constexpr std::uint64_t hash_modulus = (std::uint64_t{1} << Bits) - 1;
    if (std::isinf(v))
        return v > 0 ? 314159 : -314159;
    int e;
    double m = std::frexp(v, &e);
    std::int64_t sign = 1;
    if (m < 0) {
        sign = -1;
        m = -m;
    }
    std::uint64_t x = 0;
    while (m != 0.0) {
        x = ((x << 28) & hash_modulus) | x >> (Bits - 28);
        m *= 268435456.0;   // 2 ** 28
        e -= 28;
        const auto y = static_cast<std::uint64_t>(m);
        m -= static_cast<double>(y);
        x += y;
        if (x >= hash_modulus)
            x -= hash_modulus;
    }
    e = e >= 0 ? e % Bits : Bits - 1 - ((-1 - e) % Bits);
    x = ((x << e) & hash_modulus) | x >> (Bits - e);
    const std::uint64_t h = x * static_cast<std::uint64_t>(sign);
    return finish(static_cast<std::int64_t>(h));
}

}  // namespace

std::int64_t detail::hash_double(double v) { return hash_double_mod<61>(v); }
int detail::hash_double_32(double v) { return static_cast<int>(hash_double_mod<31>(v)); }

std::int64_t detail::hash_byte_string(const unsigned char* data, std::size_t size)
{
    if (size == 0)
        return 0;
    return finish(static_cast<std::int64_t>(siphash13(0, 0, data, size)));
}

std::int64_t detail::hash_text(const str& s)
{
    // the code points, as CPython keeps the str (PEP 393): one, two or four bytes each by the
    // largest of them
    const std::string_view text = s.view();
    // (of ASCII alone, the bytes as they are: a set's or a dict's usual str)
    if (std::all_of(text.begin(), text.end(), [](char c) { return static_cast<unsigned char>(c) < 0x80; }))
        return detail::hash_byte_string(reinterpret_cast<const unsigned char*>(text.data()), text.size());
    std::vector<std::uint32_t> points;
    points.reserve(text.size());
    std::uint32_t largest = 0;
    for (std::size_t i = 0; i < text.size();) {
        const auto c = static_cast<unsigned char>(text[i]);
        std::uint32_t cp;
        int extra;
        if (c < 0x80) {
            cp = c;
            extra = 0;
        } else if (c < 0xe0) {
            cp = c & 0x1f;
            extra = 1;
        } else if (c < 0xf0) {
            cp = c & 0x0f;
            extra = 2;
        } else {
            cp = c & 0x07;
            extra = 3;
        }
        for (int k = 1; k <= extra && i + k < text.size(); ++k)
            cp = (cp << 6) | (static_cast<unsigned char>(text[i + k]) & 0x3f);
        i += 1 + extra;
        points.push_back(cp);
        largest = cp > largest ? cp : largest;
    }
    if (points.empty())
        return 0;
    const std::size_t width = largest < 0x100 ? 1 : largest < 0x10000 ? 2 : 4;
    std::vector<unsigned char> bytes;
    bytes.reserve(points.size() * width);
    for (const std::uint32_t cp : points)
        for (std::size_t k = 0; k < width; ++k)
            bytes.push_back(static_cast<unsigned char>(cp >> (8 * k)));
    // CPython's key under PYTHONHASHSEED=0: zeros
    return finish(static_cast<std::int64_t>(siphash13(0, 0, bytes.data(), bytes.size())));
}

Int hash_str(const str& s) { return detail::hash_seen(detail::hash_text(s)); }

#if SNAKEHEAD_BIGINT
namespace detail {

namespace {

[[noreturn]] void range_past_64()
{
    fault(FaultKind::OverflowError, "a range() whose values pass 64 bits, in a for loop whose counter is a 64-bit integer");
}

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

void range_cut_fault()
{
    fault(FaultKind::OverflowError, "a range() whose values pass 64 bits, in a for loop whose counter is a 64-bit integer");
}
#endif

}  // namespace snakehead
