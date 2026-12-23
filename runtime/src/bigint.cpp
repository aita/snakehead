// SPDX-License-Identifier: MIT AND PSF-2.0
// Snakehead runtime, bigint: Python's int of any size behind the tagged word (bigint.hpp;
// docs/design/integers.md, task I1).
//
// Adapted from CPython 3.14's Objects/longobject.c: x_add, x_sub, x_mul (with its squaring),
// k_mul, kmul_split and k_lopsided_mul, v_iadd, v_isub, v_lshift, v_rshift, inplace_divrem1,
// x_divrem, _PyLong_Frexp and PyLong_AsDouble, long_hash, long_true_divide, PyLong_FromDouble,
// long_to_decimal_string_internal (with its 4300-digit checks), long_format_binary,
// long_from_binary_base and long_from_non_binary_base's checks, long_invmod and long_pow's
// handling of a modulus, long_rshift1, long_bitwise and _PyLong_GCD; and Lib/_pylong.py's
// _divmod_pos, _div2n1n and _div3n2n (the recursive division). Copyright (c) 2001 Python Software
// Foundation; All Rights Reserved. Used under the PSF License Agreement, with the rest of
// CPython's LICENSE (snakehead/runtime/LICENSE-CPYTHON). Changes: C++ over spans of digits and
// std::vector scratch, the result made a word at the end (small, or a Big on the collector's
// heap); errors raised in Snakehead's returning form; no interrupt checks (SIGCHECK); the
// power by plain left-to-right squaring, not CPython's windows (the same values); the decimal
// conversion always quadratic (CPython switches to _pylong above 1000 digits: the 4300-digit
// limit bounds it); a string's syntax checked by the caller.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <algorithm>
#include <bit>
#include <cfloat>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <limits>
#include <string>
#include <string_view>
#include <vector>
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/snakehead.hpp"
#endif

namespace snakehead::bigint {

const GcType Big::gc_type = heap_type<Big>();
const Descriptor Big::descriptor = detail::runtime_descriptor<Big>("int", Kind::Int);

namespace {

using Mag = std::vector<digit>;   // a magnitude, least significant digit first, no zero on top

// CPython's limits: the string conversion's 4300 digits and the cut-offs of its algorithms
constexpr std::int64_t max_str_digits = 4300;
constexpr std::size_t karatsuba_cutoff = 70;
constexpr std::size_t karatsuba_square_cutoff = 2 * karatsuba_cutoff;
constexpr digit decimal_base = 1000000000;   // 10**9: nine decimal digits a digit
constexpr int decimal_shift = 9;
// the most digits a Big holds: its signed count is 32 bits, and its size in bytes a size_t
constexpr std::size_t max_digits =
    std::min<std::size_t>(std::numeric_limits<std::int32_t>::max(), (std::numeric_limits<std::size_t>::max() - 64) / sizeof(digit));

[[noreturn]] void out_of_memory() { gc_failed(snakehead::gc::Status::out_of_memory); }

struct Span {
    const digit* d;
    std::size_t n;
    digit operator[](std::size_t i) const { return d[i]; }
};

Span span(const Mag& m) { return {m.data(), m.size()}; }

void normalize(Mag& m)
{
    while (!m.empty() && m.back() == 0)
        m.pop_back();
}

int bit_length_digit(digit x) { return x == 0 ? 0 : 32 - std::countl_zero(x); }

// A word read as a sign and a magnitude; a small word's digits are kept in the view itself, so
// a View is not copied.
struct View {
    int sign = 0;
    Span m{nullptr, 0};
    digit buf[3] = {0, 0, 0};

    explicit View(word w)
    {
        if (is_big(w)) {
            const Big* b = big_of(w);
            sign = b->size < 0 ? -1 : 1;
            m = {b->digits(), static_cast<std::size_t>(b->size < 0 ? -static_cast<std::int64_t>(b->size) : b->size)};
            return;
        }
        const std::int64_t v = is_bool(w) ? (w == true_word ? 1 : 0) : small_value(w);
        sign = v < 0 ? -1 : v > 0 ? 1 : 0;
        std::uint64_t u = v < 0 ? 0 - static_cast<std::uint64_t>(v) : static_cast<std::uint64_t>(v);
        std::size_t n = 0;
        while (u != 0) {
            buf[n++] = static_cast<digit>(u & digit_mask);
            u >>= shift;
        }
        m = {buf, n};
    }
    View(const View&) = delete;
    View& operator=(const View&) = delete;
};

// A new Big of the current heap with room for n digits, its size not set: an operation
// writing its result's digits there itself (lshift, bitwise), with no copy through a Mag.
static Big* new_big(std::size_t n)
{
    if (n > max_digits)
        out_of_memory();
    snakehead::gc::Heap& heap = snakehead::gc::current_heap();
    void* p = allocate(heap, sizeof(Big) + n * sizeof(digit));
    Object* base = snakehead::detail::typed_cell<Big>(p);
    snakehead::detail::adopt(heap, p, base);
    Big* b = snakehead::detail::construct_typed<Big>(heap, p);
    b->capacity = static_cast<std::uint32_t>(n);
    b->size = 0;
    return b;
}

// The word of sign * m: small when it fits, else a new Big.
word make(int sign, const digit* d, std::size_t n)
{
    while (n > 0 && d[n - 1] == 0)
        --n;
    if (n == 0)
        return from_small(0);
    if (n < 3 || (n == 3 && d[2] <= 4)) {   // below 2**63: the value fits a uint64 first
        std::uint64_t u = 0;
        for (std::size_t i = n; i-- > 0;)
            u = (u << shift) | d[i];
        // magnitudes up to 2**62 - 1, and 2**62 for a negative value
        if (u < (std::uint64_t{1} << 62) || (sign < 0 && u == (std::uint64_t{1} << 62)))
            return from_small(sign < 0 ? static_cast<std::int64_t>(0 - u) : static_cast<std::int64_t>(u));
    }
    Big* b = new_big(n);
    b->size = sign < 0 ? -static_cast<std::int32_t>(n) : static_cast<std::int32_t>(n);
    std::memcpy(b->digits(), d, n * sizeof(digit));
    return word_of(b);
}

word make(int sign, const Mag& m) { return make(sign, m.data(), m.size()); }

// -- magnitudes (longobject.c) ------------------------------------------------------------

int cmp_mag(Span a, Span b)
{
    if (a.n != b.n)
        return a.n < b.n ? -1 : 1;
    for (std::size_t i = a.n; i-- > 0;)
        if (a[i] != b[i])
            return a[i] < b[i] ? -1 : 1;
    return 0;
}

std::int64_t bit_length_mag(Span a)
{
    if (a.n == 0)
        return 0;
    return static_cast<std::int64_t>(a.n - 1) * shift + bit_length_digit(a[a.n - 1]);
}

// x_add: |a| + |b|
Mag x_add(Span a, Span b)
{
    if (a.n < b.n)
        std::swap(a, b);
    Mag z(a.n + 1);
    digit carry = 0;
    std::size_t i = 0;
    for (; i < b.n; ++i) {
        carry += a[i] + b[i];
        z[i] = carry & digit_mask;
        carry >>= shift;
    }
    for (; i < a.n; ++i) {
        carry += a[i];
        z[i] = carry & digit_mask;
        carry >>= shift;
    }
    z[i] = carry;
    normalize(z);
    return z;
}

// x_sub: |a| - |b| for |a| >= |b|
Mag x_sub(Span a, Span b)
{
    Mag z(a.n);
    digit borrow = 0;
    std::size_t i = 0;
    for (; i < b.n; ++i) {
        borrow = a[i] - b[i] - borrow;
        z[i] = borrow & digit_mask;
        borrow >>= shift;
        borrow &= 1;   // keep only one sign bit
    }
    for (; i < a.n; ++i) {
        borrow = a[i] - borrow;
        z[i] = borrow & digit_mask;
        borrow >>= shift;
        borrow &= 1;
    }
    normalize(z);
    return z;
}

// x_add and x_sub into z (a.n + 1 digits for the sum, a.n for the difference): the digits'
// count, no zero on top. For a result that fits a buffer on the stack (add, sub).
std::size_t x_add_to(digit* z, Span a, Span b)
{
    if (a.n < b.n)
        std::swap(a, b);
    digit carry = 0;
    std::size_t i = 0;
    for (; i < b.n; ++i) {
        carry += a[i] + b[i];
        z[i] = carry & digit_mask;
        carry >>= shift;
    }
    for (; i < a.n; ++i) {
        carry += a[i];
        z[i] = carry & digit_mask;
        carry >>= shift;
    }
    z[i] = carry;
    std::size_t n = a.n + 1;
    while (n > 0 && z[n - 1] == 0)
        --n;
    return n;
}

std::size_t x_sub_to(digit* z, Span a, Span b)
{
    digit borrow = 0;
    std::size_t i = 0;
    for (; i < b.n; ++i) {
        borrow = a[i] - b[i] - borrow;
        z[i] = borrow & digit_mask;
        borrow >>= shift;
        borrow &= 1;
    }
    for (; i < a.n; ++i) {
        borrow = a[i] - borrow;
        z[i] = borrow & digit_mask;
        borrow >>= shift;
        borrow &= 1;
    }
    std::size_t n = a.n;
    while (n > 0 && z[n - 1] == 0)
        --n;
    return n;
}

// The operands under it compute on the stack; past it a result is written in its own cell
// (sum_in_cell, product_in_cell) or, for a division and Karatsuba's products, in a Mag.
constexpr std::size_t stack_digits = 64;

// sa * |a| + sb * |b| into z (a digit more than the longer of the two; it may be a's own or
// b's): the result's sign, its count in *n.
int add_to(digit* z, std::size_t* n, int sa, Span a, int sb, Span b)
{
    if (sa == 0) {
        std::memmove(z, b.d, b.n * sizeof(digit));
        *n = b.n;
        return sb;
    }
    if (sb == 0) {
        std::memmove(z, a.d, a.n * sizeof(digit));
        *n = a.n;
        return sa;
    }
    if (sa == sb) {
        *n = x_add_to(z, a, b);
        return sa;
    }
    const int c = cmp_mag(a, b);
    if (c == 0) {
        *n = 0;
        return 0;
    }
    *n = c > 0 ? x_sub_to(z, a, b) : x_sub_to(z, b, a);
    return c > 0 ? sa : sb;
}

// (mul_to and fdivmod_to, the same for a product and a division, are below x_mul and x_divrem)

// v_iadd: x[0:m] += y[0:n], m >= n; the carry out
digit v_iadd(digit* x, std::size_t m, const digit* y, std::size_t n)
{
    digit carry = 0;
    std::size_t i = 0;
    for (; i < n; ++i) {
        carry += x[i] + y[i];
        x[i] = carry & digit_mask;
        carry >>= shift;
    }
    for (; carry && i < m; ++i) {
        carry += x[i];
        x[i] = carry & digit_mask;
        carry >>= shift;
    }
    return carry;
}

// v_isub: x[0:m] -= y[0:n], m >= n; the borrow out
digit v_isub(digit* x, std::size_t m, const digit* y, std::size_t n)
{
    digit borrow = 0;
    std::size_t i = 0;
    for (; i < n; ++i) {
        borrow = x[i] - y[i] - borrow;
        x[i] = borrow & digit_mask;
        borrow >>= shift;
        borrow &= 1;
    }
    for (; borrow && i < m; ++i) {
        borrow = x[i] - borrow;
        x[i] = borrow & digit_mask;
        borrow >>= shift;
        borrow &= 1;
    }
    return borrow;
}

// v_lshift: z[0:m] = a[0:m] << d (0 <= d < shift); the bits shifted out at the top
digit v_lshift(digit* z, const digit* a, std::size_t m, int d)
{
    digit carry = 0;
    for (std::size_t i = 0; i < m; ++i) {
        const twodigits acc = static_cast<twodigits>(a[i]) << d | carry;
        z[i] = static_cast<digit>(acc) & digit_mask;
        carry = static_cast<digit>(acc >> shift);
    }
    return carry;
}

// v_rshift: z[0:m] = a[0:m] >> d (0 <= d < shift); the bits shifted out at the bottom
digit v_rshift(digit* z, const digit* a, std::size_t m, int d)
{
    digit carry = 0;
    const digit mask = (digit{1} << d) - 1U;
    for (std::size_t i = m; i-- > 0;) {
        const twodigits acc = static_cast<twodigits>(carry) << shift | a[i];
        carry = static_cast<digit>(acc) & mask;
        z[i] = static_cast<digit>(acc >> d);
    }
    return carry;
}

// x_mul: grade-school multiplication, squaring when a and b are the same digits (HAC 14.16),
// into z (a.n + b.n digits, whatever they hold): the digits' count, no zero on top
std::size_t x_mul_to(digit* z, Span a, Span b)
{
    if (a.d == b.d && a.n == b.n) {
        std::memset(z, 0, (a.n + b.n) * sizeof(digit));
        const digit* paend = a.d + a.n;
        for (std::size_t i = 0; i < a.n; ++i) {
            twodigits f = a[i];
            digit* pz = z + (i << 1);
            const digit* pa = a.d + i + 1;
            twodigits carry = *pz + f * f;
            *pz++ = static_cast<digit>(carry & digit_mask);
            carry >>= shift;
            f <<= 1;
            while (pa < paend) {
                carry += *pz + *pa++ * f;
                *pz++ = static_cast<digit>(carry & digit_mask);
                carry >>= shift;
            }
            if (carry) {
                carry += *pz;
                *pz = static_cast<digit>(carry & digit_mask);
                carry >>= shift;
                if (carry)
                    pz[1] = static_cast<digit>(carry);
            }
        }
    } else {
        // the first row is written, each later one added to it, its last carry a digit no
        // earlier row reached: nothing to zero first
        std::memset(z, 0, (a.n == 0 ? b.n : 0) * sizeof(digit));
        for (std::size_t i = 0; i < a.n; ++i) {
            twodigits carry = 0;
            const twodigits f = a[i];
            digit* pz = z + i;
            if (i == 0) {
                for (std::size_t j = 0; j < b.n; ++j) {
                    carry += b[j] * f;
                    *pz++ = static_cast<digit>(carry & digit_mask);
                    carry >>= shift;
                }
            } else {
                for (std::size_t j = 0; j < b.n; ++j) {
                    carry += *pz + b[j] * f;
                    *pz++ = static_cast<digit>(carry & digit_mask);
                    carry >>= shift;
                }
            }
            *pz = static_cast<digit>(carry);
        }
    }
    std::size_t n = a.n + b.n;
    while (n > 0 && z[n - 1] == 0)
        --n;
    return n;
}

Mag x_mul(Span a, Span b)
{
    Mag z(a.n + b.n);
    z.resize(x_mul_to(z.data(), a, b));
    return z;
}

Mag k_mul(Span a, Span b);

// k_lopsided_mul: b at least twice as long as a, a past the cut-off: b in slices as long as a
Mag k_lopsided_mul(Span a, Span b)
{
    Mag ret(a.n + b.n, 0);
    std::size_t done = 0, left = b.n;
    while (left > 0) {
        const std::size_t take = std::min(left, a.n);
        Span slice{b.d + done, take};
        while (slice.n > 0 && slice[slice.n - 1] == 0)
            --slice.n;
        const Mag product = k_mul(a, slice);
        v_iadd(ret.data() + done, ret.size() - done, product.data(), product.size());
        left -= take;
        done += take;
    }
    normalize(ret);
    return ret;
}

// k_mul: Karatsuba (Knuth 4.3.3), |a| * |b|
Mag k_mul(Span a, Span b)
{
    const bool same = a.d == b.d && a.n == b.n;
    if (a.n > b.n)
        std::swap(a, b);
    if (a.n <= (same ? karatsuba_square_cutoff : karatsuba_cutoff))
        return a.n == 0 ? Mag() : x_mul(a, b);
    if (2 * a.n <= b.n)
        return k_lopsided_mul(a, b);
    const std::size_t sh = b.n >> 1;
    // kmul_split: |n| == (high << sh digits) + low
    const auto split = [sh](Span n, Mag& hi, Mag& lo) {
        const std::size_t size_lo = std::min(n.n, sh);
        lo.assign(n.d, n.d + size_lo);
        hi.assign(n.d + size_lo, n.d + n.n);
        normalize(lo);
        normalize(hi);
    };
    Mag ah, al, bh, bl;
    split(a, ah, al);
    if (same) {
        bh = ah;
        bl = al;
    } else {
        split(b, bh, bl);
    }
    Mag ret(a.n + b.n, 0);
    const Mag t1 = k_mul(span(ah), same ? span(ah) : span(bh));
    std::copy(t1.begin(), t1.end(), ret.begin() + static_cast<std::ptrdiff_t>(2 * sh));
    const Mag t2 = k_mul(span(al), same ? span(al) : span(bl));
    std::copy(t2.begin(), t2.end(), ret.begin());
    const std::size_t i = ret.size() - sh;
    v_isub(ret.data() + sh, i, t2.data(), t2.size());
    v_isub(ret.data() + sh, i, t1.data(), t1.size());
    const Mag s1 = x_add(span(ah), span(al));
    // (the sum bh + bl is a temporary that lives to the end of the full expression)
    const Mag t3 = same ? k_mul(span(s1), span(s1)) : k_mul(span(s1), span(x_add(span(bh), span(bl))));
    v_iadd(ret.data() + sh, i, t3.data(), t3.size());
    normalize(ret);
    return ret;
}

Mag mul_mag(Span a, Span b) { return k_mul(a, b); }

// |a| * |b| into z (a.n + b.n digits) by the schoolbook algorithm, for magnitudes one of
// which is within Karatsuba's cut-off (as both are under stack_digits): the digits' count
static_assert(stack_digits <= karatsuba_cutoff);
std::size_t mul_to(digit* z, Span a, Span b) { return a.n > b.n ? x_mul_to(z, b, a) : x_mul_to(z, a, b); }

// inplace_divrem1: z = a / n (z may be a), the remainder; 0 < n < digit_base
digit divrem1(digit* z, const digit* a, std::size_t size, digit n)
{
    twodigits rem = 0;
    for (std::size_t i = size; i-- > 0;) {
        const twodigits dividend = rem << shift | a[i];
        const digit q = static_cast<digit>(dividend / n);
        rem = dividend - static_cast<twodigits>(q) * n;
        z[i] = q;
    }
    return static_cast<digit>(rem);
}

// x_divrem: Knuth's algorithm D, |v| = q * |w| + r with |w| of two digits or more, |v| >= |w|.
// The quotient into a (v1.n - w1.n + 1 digits), its digits written counted in the result; the
// remainder into rem (w1.n digits), zeros on top left in both; v (v1.n + 1 digits) and w (w1.n)
// are scratch. a may be null where the quotient is not wanted.
std::size_t x_divrem_to(digit* a, digit* rem, digit* v, digit* w, Span v1, Span w1)
{
    std::size_t size_v = v1.n;
    const std::size_t size_w = w1.n;
    // normalize: w's top digit gets its top bit set; v shifted by as much
    const int d = shift - bit_length_digit(w1[size_w - 1]);
    v_lshift(w, w1.d, size_w, d);
    const digit carry = v_lshift(v, v1.d, size_v, d);
    if (carry != 0 || v[size_v - 1] >= w[size_w - 1]) {
        v[size_v] = carry;
        size_v++;
    }
    // v[size_v-1] < w[size_w-1]: the quotient has k = size_v - size_w digits
    const std::size_t k = size_v - size_w;
    digit* v0 = v;
    const digit* w0 = w;
    const digit wm1 = w0[size_w - 1];
    const digit wm2 = w0[size_w - 2];
    for (std::size_t j = k; j-- > 0;) {
        digit* vk = v0 + j;
        // the quotient digit's estimate, which may be one too large (rarely)
        const digit vtop = vk[size_w];
        const twodigits vv = (static_cast<twodigits>(vtop) << shift) | vk[size_w - 1];
        digit q = static_cast<digit>(vv / wm1);
        digit r = static_cast<digit>(vv % wm1);
        while (static_cast<twodigits>(wm2) * q > ((static_cast<twodigits>(r) << shift) | vk[size_w - 2])) {
            --q;
            r += wm1;
            if (r >= digit_base)
                break;
        }
        // vk[0:size_w+1] -= q * w0[0:size_w]
        std::int32_t zhi = 0;
        for (std::size_t i = 0; i < size_w; ++i) {
            const stwodigits z = static_cast<std::int32_t>(vk[i]) + zhi - static_cast<stwodigits>(q) * static_cast<stwodigits>(w0[i]);
            vk[i] = static_cast<digit>(z) & digit_mask;
            zhi = static_cast<std::int32_t>(z >> shift);   // arithmetic (C++20)
        }
        // add w back if q was too large
        if (static_cast<std::int32_t>(vtop) + zhi < 0) {
            digit c = 0;
            for (std::size_t i = 0; i < size_w; ++i) {
                c += vk[i] + w0[i];
                vk[i] = c & digit_mask;
                c >>= shift;
            }
            --q;
        }
        if (a != nullptr)
            a[j] = q;
    }
    v_rshift(rem, v0, size_w, d);
    return k;
}

Mag x_divrem(Span v1, Span w1, Mag& rem)
{
    Mag a(v1.n - w1.n + 1), v(v1.n + 1), w(w1.n);
    rem.resize(w1.n);
    a.resize(x_divrem_to(a.data(), rem.data(), v.data(), w.data(), v1, w1));
    normalize(rem);
    normalize(a);
    return a;
}

void divrem_bz(Span a, Span b, Mag& q, Mag& r);

// |a| = q * |b| + r, b not zero, by the schoolbook algorithm (x_divrem)
void divrem_school(Span a, Span b, Mag& q, Mag& r)
{
    if (cmp_mag(a, b) < 0) {
        q.clear();
        r.assign(a.d, a.d + a.n);
        return;
    }
    if (b.n == 1) {
        q.assign(a.n, 0);
        const digit rem = divrem1(q.data(), a.d, a.n, b[0]);
        normalize(q);
        r.clear();
        if (rem != 0)
            r.push_back(rem);
        return;
    }
    q = x_divrem(a, b, r);
}

// |a| = q * |b| + r, b not zero. Past CPython's threshold (longobject.c, long_divrem: a
// divisor of more than 300 digits and a quotient of more than 150) the recursive division of
// CPython's _pylong.int_divmod (divrem_bz), whose products are Karatsuba's; below it the
// schoolbook algorithm, which is CPython's there.
void divrem_mag(Span a, Span b, Mag& q, Mag& r)
{
    if (b.n > 300 && a.n > b.n + 150)
        divrem_bz(a, b, q, r);
    else
        divrem_school(a, b, q, r);
}

Mag shl_mag(Span a, std::uint64_t n)
{
    if (a.n == 0)
        return Mag();
    const std::size_t digits = static_cast<std::size_t>(n / shift);
    const int bits = static_cast<int>(n % shift);
    if (digits >= max_digits - a.n - 1)
        out_of_memory();
    Mag z(a.n + digits + 1, 0);
    z[a.n + digits] = v_lshift(z.data() + digits, a.d, a.n, bits);
    normalize(z);
    return z;
}

// |a| >> n toward zero; *lost: a bit shifted out was set
Mag shr_mag(Span a, std::uint64_t n, bool* lost)
{
    const std::uint64_t digits = n / shift;
    const int bits = static_cast<int>(n % shift);
    *lost = false;
    if (digits >= a.n) {
        *lost = a.n > 0;
        return Mag();
    }
    const std::size_t dd = static_cast<std::size_t>(digits);
    for (std::size_t i = 0; i < dd && !*lost; ++i)
        *lost = a[i] != 0;
    Mag z(a.n - dd, 0);
    if (v_rshift(z.data(), a.d + dd, a.n - dd, bits) != 0)
        *lost = true;
    normalize(z);
    return z;
}

// -- the recursive division (CPython 3.14's Lib/_pylong.py: _divmod_pos, _div2n1n,
// _div3n2n; Burnikel and Ziegler's), on magnitudes, so that nothing it computes is on the
// collector's heap; its digits base 2**n, n the divisor's bit length ----------------------

namespace bz {

Mag shl(const Mag& a, std::uint64_t n) { return shl_mag(span(a), n); }
Mag shr(const Mag& a, std::uint64_t n)
{
    bool lost = false;
    return shr_mag(span(a), n, &lost);
}
// a & (2**n - 1)
Mag low(const Mag& a, std::uint64_t n)
{
    const std::size_t digits = static_cast<std::size_t>(n / shift);
    if (digits >= a.size())
        return a;
    Mag z(a.begin(), a.begin() + static_cast<std::ptrdiff_t>(digits) + 1);
    z[digits] &= (digit{1} << (n % shift)) - 1;
    normalize(z);
    return z;
}
Mag add(const Mag& a, const Mag& b) { return x_add(span(a), span(b)); }
Mag sub(const Mag& a, const Mag& b) { return x_sub(span(a), span(b)); }   // a >= b
Mag mul(const Mag& a, const Mag& b) { return a.empty() || b.empty() ? Mag() : k_mul(span(a), span(b)); }
int cmp(const Mag& a, const Mag& b) { return cmp_mag(span(a), span(b)); }
std::uint64_t bits(const Mag& a) { return static_cast<std::uint64_t>(bit_length_mag(span(a))); }

// _DIV_LIMIT: past it a quotient's bits are found by recursion
constexpr std::uint64_t limit = 4000;

void div2n1n(Mag a, Mag b, std::uint64_t n, Mag& q, Mag& r);

// a12 * 2**n + a3 divided by b = b1 * 2**n + b2, the quotient below 2**n
void div3n2n(const Mag& a12, const Mag& a3, const Mag& b, const Mag& b1, const Mag& b2, std::uint64_t n, Mag& q, Mag& r)
{
    if (cmp(shr(a12, n), b1) == 0) {
        // q = 2**n - 1, r = a12 - b1 * 2**n + b1
        q = sub(shl(Mag{1}, n), Mag{1});
        r = add(sub(a12, shl(b1, n)), b1);
    } else {
        div2n1n(a12, b1, n, q, r);
    }
    // r * 2**n + a3 - q * b2, made not negative by taking b back from q (twice at most)
    Mag t = add(shl(r, n), a3);
    const Mag d = mul(q, b2);
    while (cmp(t, d) < 0) {
        q = sub(q, Mag{1});
        t = add(t, b);
    }
    r = sub(t, d);
}

// a < 2**n * b, b of n bits exactly
void div2n1n(Mag a, Mag b, std::uint64_t n, Mag& q, Mag& r)
{
    const std::uint64_t ab = bits(a);
    if (ab <= n || ab - n <= limit) {
        divrem_school(span(a), span(b), q, r);
        return;
    }
    const bool pad = (n & 1) != 0;
    if (pad) {
        a = shl(a, 1);
        b = shl(b, 1);
        ++n;
    }
    const std::uint64_t half = n >> 1;
    const Mag b1 = shr(b, half), b2 = low(b, half);
    Mag q1, q2, r1;
    div3n2n(shr(a, n), low(shr(a, half), half), b, b1, b2, half, q1, r1);
    div3n2n(r1, low(a, half), b, b1, b2, half, q2, r);
    if (pad)
        r = shr(r, 1);
    q = add(shl(q1, half), q2);
}

}  // namespace bz

void divrem_bz(Span a0, Span b0, Mag& q, Mag& r)
{
    const Mag a(a0.d, a0.d + a0.n), b(b0.d, b0.d + b0.n);
    const std::uint64_t n = bz::bits(b);
    const std::uint64_t k = (bz::bits(a) + n - 1) / n;   // a's digits base 2**n
    Mag rem;
    q.clear();
    for (std::uint64_t i = k; i-- > 0;) {
        Mag qi, ri;
        bz::div2n1n(bz::add(bz::shl(rem, n), bz::low(bz::shr(a, i * n), n)), b, n, qi, ri);
        q = bz::add(bz::shl(q, n), qi);
        rem = std::move(ri);
    }
    r = std::move(rem);
}

// -- gcd: Lehmer's algorithm (CPython 3.14's longobject.c, _PyLong_GCD), on magnitudes ----

Mag gcd_mag(Mag a, Mag b)
{
    if (cmp_mag(span(a), span(b)) < 0)
        std::swap(a, b);
    Mag c, d, q, r;
    std::size_t size_a;
    while ((size_a = a.size()) > 2) {
        const int nbits = bit_length_digit(a[size_a - 1]);
        const std::size_t size_b = b.size();
        if (size_b == 0)
            return a;
        // the top 2 * shift bits of a into x, and the bits of b at the same places into y
        stwodigits x = static_cast<stwodigits>((static_cast<twodigits>(a[size_a - 1]) << (2 * shift - nbits))
                                               | (static_cast<twodigits>(a[size_a - 2]) << (shift - nbits))
                                               | (a[size_a - 3] >> nbits));
        stwodigits y = static_cast<stwodigits>((size_b >= size_a - 2 ? b[size_a - 3] >> nbits : 0)
                                               | (size_b >= size_a - 1 ? static_cast<twodigits>(b[size_a - 2]) << (shift - nbits) : 0)
                                               | (size_b >= size_a ? static_cast<twodigits>(b[size_a - 1]) << (2 * shift - nbits) : 0));
        // the inner loop: A, B, C, D never grow past the digit mask
        stwodigits A = 1, B = 0, C = 0, D = 1;
        int k = 0;
        for (;; ++k) {
            if (y - C == 0)
                break;
            const stwodigits qq = (x + (A - 1)) / (y - C);
            const stwodigits s = B + qq * D;
            stwodigits t = x - qq * y;
            if (s > t)
                break;
            x = y;
            y = t;
            t = A + qq * C;
            A = D;
            B = C;
            C = s;
            D = t;
        }
        if (k == 0) {
            // no progress: a Euclidean step
            divrem_mag(span(a), span(b), q, r);
            a = std::move(b);
            b = std::move(r);
            continue;
        }
        // a, b = A*b - B*a, D*a - C*b if k is odd; A*a - B*b, D*b - C*a if even
        if (k & 1) {
            stwodigits T = -A;
            A = -B;
            B = T;
            T = -C;
            C = -D;
            D = T;
        }
        c.assign(size_a, 0);
        d.assign(size_a, 0);
        stwodigits c_carry = 0, d_carry = 0;
        std::size_t i = 0;
        for (; i < size_b; ++i) {
            c_carry += A * static_cast<stwodigits>(a[i]) - B * static_cast<stwodigits>(b[i]);
            d_carry += D * static_cast<stwodigits>(b[i]) - C * static_cast<stwodigits>(a[i]);
            c[i] = static_cast<digit>(c_carry & digit_mask);
            d[i] = static_cast<digit>(d_carry & digit_mask);
            c_carry >>= shift;
            d_carry >>= shift;
        }
        for (; i < size_a; ++i) {
            c_carry += A * static_cast<stwodigits>(a[i]);
            d_carry -= C * static_cast<stwodigits>(a[i]);
            c[i] = static_cast<digit>(c_carry & digit_mask);
            d[i] = static_cast<digit>(d_carry & digit_mask);
            c_carry >>= shift;
            d_carry >>= shift;
        }
        normalize(c);
        normalize(d);
        std::swap(a, c);
        std::swap(b, d);
    }
    // a fits 60 bits, so b does: Euclid on machine words
    twodigits x = 0, y = 0;
    for (std::size_t i = a.size(); i-- > 0;)
        x = (x << shift) | a[i];
    for (std::size_t i = b.size(); i-- > 0;)
        y = (y << shift) | b[i];
    while (y != 0) {
        const twodigits t = y;
        y = x % y;
        x = t;
    }
    Mag z;
    while (x != 0) {
        z.push_back(static_cast<digit>(x & digit_mask));
        x >>= shift;
    }
    return z;
}

// -- signed values ----------------------------------------------------------------------

struct Num {
    int sign = 0;
    Mag m;
    Span s() const { return span(m); }
};

Num num_of(const View& v) { return {v.sign, Mag(v.m.d, v.m.d + v.m.n)}; }

Num num(int sign, Mag m)
{
    normalize(m);
    return {m.empty() ? 0 : sign, std::move(m)};
}

Num num_add(int sa, Span a, int sb, Span b)
{
    if (sa == 0)
        return num(sb, Mag(b.d, b.d + b.n));
    if (sb == 0)
        return num(sa, Mag(a.d, a.d + a.n));
    if (sa == sb)
        return num(sa, x_add(a, b));
    const int c = cmp_mag(a, b);
    if (c == 0)
        return Num{};
    return c > 0 ? num(sa, x_sub(a, b)) : num(sb, x_sub(b, a));
}

Num num_mul(const Num& a, const Num& b) { return num(a.sign * b.sign, mul_mag(a.s(), b.s())); }


Num num_sub(const Num& a, const Num& b) { return num_add(a.sign, a.s(), -b.sign, b.s()); }

// floor division and modulo (l_divmod): the remainder takes the divisor's sign
void num_fdivmod(int sa, Span a, int sb, Span b, Num& q, Num& r)
{
    Mag qm, rm;
    divrem_mag(a, b, qm, rm);
    q = num(sa * sb, std::move(qm));
    r = num(sa, std::move(rm));
    if (r.sign != 0 && r.sign != sb) {
        const digit one = 1;
        q = num_add(q.sign, q.s(), -1, Span{&one, 1});
        r = num_add(r.sign, r.s(), sb, b);
    }
}

void num_fdivmod(const Num& a, const Num& b, Num& q, Num& r) { num_fdivmod(a.sign, a.s(), b.sign, b.s(), q, r); }

// num_fdivmod on the stack, |a| and |b| under stack_digits, b not zero: the quotient (of sign
// sa * sb) into q, null where it is not wanted, and the remainder into r (stack_digits + 1
// digits each), their counts in *nq and *nr; the remainder's sign.
int fdivmod_to(digit* q, std::size_t* nq, digit* r, std::size_t* nr, int sa, Span a, int sb, Span b)
{
    std::size_t n = 0;   // the quotient's digits
    if (cmp_mag(a, b) < 0) {
        std::memcpy(r, a.d, a.n * sizeof(digit));
        *nr = a.n;
    } else if (b.n == 1) {
        digit scratch[stack_digits];
        r[0] = divrem1(q != nullptr ? q : scratch, a.d, a.n, b[0]);
        *nr = 1;
        n = a.n;
    } else {
        digit v[stack_digits + 1], w[stack_digits];
        n = x_divrem_to(q, r, v, w, a, b);
        *nr = b.n;
    }
    while (*nr > 0 && r[*nr - 1] == 0)
        --*nr;
    if (*nr == 0 || sa == sb) {
        *nq = n;   // make() drops the zeros on top
        return *nr == 0 ? 0 : sa;
    }
    // rounded toward zero, floor is one below: |q| + 1, and |b| - |r| with b's sign
    *nr = x_sub_to(r, b, Span{r, *nr});
    if (q != nullptr) {
        q[n] = 0;
        for (std::size_t i = 0; (q[i] = (q[i] + 1) & digit_mask) == 0; ++i) {
        }
        ++n;
    }
    *nq = n;
    return sb;
}

Num num_mod(const Num& a, const Num& b)
{
    Num q, r;
    num_fdivmod(a, b, q, r);
    return r;
}

bool is_one(const Num& a) { return a.sign == 1 && a.m.size() == 1 && a.m[0] == 1; }

word make(const Num& a) { return make(a.sign, a.m); }

// The two's complement of v in n digits (n more than its own), and whether it is negative.
Mag twos(const View& v, std::size_t n)
{
    Mag z(n, 0);
    std::copy(v.m.d, v.m.d + v.m.n, z.begin());
    if (v.sign < 0) {
        // -v - 1, complemented: the bits of v
        const digit one = 1;
        v_isub(z.data(), n, &one, 1);
        for (digit& d : z)
            d = ~d & digit_mask;
    }
    return z;
}

enum class BitOp { And, Or, Xor };

// long_bitwise: & | ^ on infinite two's complements
word bitwise(word a, word b, BitOp op)
{
    if (is_bool(a) && is_bool(b)) {
        const bool x = a == true_word, y = b == true_word;
        return from_bool(op == BitOp::And ? (x && y) : op == BitOp::Or ? (x || y) : (x != y));
    }
    if (is_small(a) && is_small(b)) {
        const std::int64_t x = small_value(a), y = small_value(b);
        return from_small(op == BitOp::And ? (x & y) : op == BitOp::Or ? (x | y) : (x ^ y));
    }
    // a big one & a small one not negative: within the small one's bits, the big one's low
    // 64 bits in two's complement (low_bits)
    if (op == BitOp::And && (is_small(a) || is_small(b))) {
        const word s = is_small(a) ? a : b, other = is_small(a) ? b : a;
        if (small_value(s) >= 0 && !is_bool(other))
            return from_small(static_cast<std::int64_t>(low_bits(other) & static_cast<std::uint64_t>(small_value(s))));
    }
    const View va(a), vb(b);
    // | of two non-negative ints, one of more than 3 digits: its digits are the result's top,
    // so the result is big; written in its cell, with no two's complements
    if (op == BitOp::Or && va.sign >= 0 && vb.sign >= 0 && std::max(va.m.n, vb.m.n) > 3) {
        const Span lo = va.m.n < vb.m.n ? va.m : vb.m, hi = va.m.n < vb.m.n ? vb.m : va.m;
        Big* r = new_big(hi.n);
        digit* z = r->digits();
        for (std::size_t i = 0; i < lo.n; ++i)
            z[i] = hi.d[i] | lo.d[i];
        std::memcpy(z + lo.n, hi.d + lo.n, (hi.n - lo.n) * sizeof(digit));
        r->size = static_cast<std::int32_t>(hi.n);
        return word_of(r);
    }
    const std::size_t n = std::max(va.m.n, vb.m.n) + 1;
    const Mag x = twos(va, n), y = twos(vb, n);
    const bool nx = va.sign < 0, ny = vb.sign < 0;
    const bool negative = op == BitOp::And ? (nx && ny) : op == BitOp::Or ? (nx || ny) : (nx != ny);
    Mag z(n);
    for (std::size_t i = 0; i < n; ++i)
        z[i] = (op == BitOp::And ? (x[i] & y[i]) : op == BitOp::Or ? (x[i] | y[i]) : (x[i] ^ y[i])) & digit_mask;
    if (negative) {
        // the value is -(complement + 1)
        for (digit& d : z)
            d = ~d & digit_mask;
        const digit one = 1;
        z.push_back(0);
        v_iadd(z.data(), z.size(), &one, 1);
    }
    return make(negative ? -1 : 1, z);
}

std::string exceeds_to_str()
{
    return "Exceeds the limit (" + std::to_string(max_str_digits)
         + " digits) for integer string conversion; use sys.set_int_max_str_digits() to increase the limit";
}

// _PyLong_Frexp: |a| = x * 2**e, 0.5 <= x < 1, x rounded to 53 bits half to even
double frexp_mag(Span a, std::int64_t& e)
{
    if (a.n == 0) {
        e = 0;
        return 0.0;
    }
    digit x_digits[2 + (DBL_MANT_DIG + 1) / shift] = {};
    static const int half_even_correction[8] = {0, -1, -2, 1, 0, -1, 2, 1};
    std::int64_t a_bits = bit_length_mag(a);
    std::size_t x_size;
    if (a_bits <= DBL_MANT_DIG + 2) {
        const std::size_t shift_digits = static_cast<std::size_t>((DBL_MANT_DIG + 2 - a_bits) / shift);
        const int shift_bits = static_cast<int>((DBL_MANT_DIG + 2 - a_bits) % shift);
        x_size = shift_digits;
        const digit rem = v_lshift(x_digits + x_size, a.d, a.n, shift_bits);
        x_size += a.n;
        x_digits[x_size++] = rem;
    } else {
        std::size_t shift_digits = static_cast<std::size_t>((a_bits - DBL_MANT_DIG - 2) / shift);
        const int shift_bits = static_cast<int>((a_bits - DBL_MANT_DIG - 2) % shift);
        const digit rem = v_rshift(x_digits, a.d + shift_digits, a.n - shift_digits, shift_bits);
        x_size = a.n - shift_digits;
        // the lowest bit sticky: set if any bit shifted out was
        if (rem)
            x_digits[0] |= 1;
        else
            while (shift_digits > 0)
                if (a[--shift_digits]) {
                    x_digits[0] |= 1;
                    break;
                }
    }
    x_digits[0] = static_cast<digit>(static_cast<int>(x_digits[0]) + half_even_correction[x_digits[0] & 7]);
    double dx = x_digits[--x_size];
    while (x_size > 0)
        dx = dx * digit_base + x_digits[--x_size];
    dx /= 4.0 * 9007199254740992.0;   // 2**(DBL_MANT_DIG + 2)
    if (dx == 1.0) {
        dx = 0.5;
        a_bits += 1;
    }
    e = a_bits;
    return dx;
}

// PyLong_FromDouble's digits: the magnitude of trunc(x), x finite
Mag mag_of_double(double x)
{
    x = std::fabs(std::trunc(x));
    if (x < 1.0)
        return Mag();
    int expo = 0;
    double frac = std::frexp(x, &expo);   // x = frac * 2**expo, 0.5 <= frac < 1
    const std::size_t ndig = static_cast<std::size_t>((expo - 1) / shift + 1);
    Mag v(ndig, 0);
    frac = std::ldexp(frac, (expo - 1) % shift + 1);
    for (std::size_t i = ndig; i-- > 0;) {
        const auto bits = static_cast<digit>(frac);
        v[i] = bits;
        frac = frac - static_cast<double>(bits);
        frac = std::ldexp(frac, shift);
    }
    normalize(v);
    return v;
}

}  // namespace

// -- making words ------------------------------------------------------------------------

word from_i64(std::int64_t v)
{
    if (fits_small(v))
        return from_small(v);
    std::uint64_t u = v < 0 ? 0 - static_cast<std::uint64_t>(v) : static_cast<std::uint64_t>(v);
    digit d[3] = {};
    for (digit& x : d) {
        x = static_cast<digit>(u & digit_mask);
        u >>= shift;
    }
    return make(v < 0 ? -1 : 1, d, 3);
}

word from_u64(std::uint64_t u)
{
    if (u <= static_cast<std::uint64_t>(small_max))
        return from_small(static_cast<std::int64_t>(u));
    digit d[3] = {};
    for (digit& x : d) {
        x = static_cast<digit>(u & digit_mask);
        u >>= shift;
    }
    return make(1, d, 3);
}

word from_i128(std::int64_t hi, std::uint64_t lo)
{
    const bool negative = hi < 0;
    std::uint64_t h = static_cast<std::uint64_t>(hi), l = lo;
    if (negative) {   // the magnitude: the two's complement negated
        l = ~l + 1;
        h = ~h + (l == 0 ? 1 : 0);
    }
    digit d[5] = {};
    for (digit& x : d) {
        x = static_cast<digit>(l & digit_mask);
        l = (l >> shift) | (h << (64 - shift));
        h >>= shift;
    }
    return make(negative ? -1 : 1, d, 5);
}

word from_digits(std::string_view text, int base, bool negative)
{
    const auto value_of = [](char c) -> digit {
        return c <= '9' ? static_cast<digit>(c - '0') : c >= 'a' ? static_cast<digit>(c - 'a' + 10) : static_cast<digit>(c - 'A' + 10);
    };
    Mag z;
    if ((base & (base - 1)) == 0) {
        // long_from_binary_base: the bits of each character, from the least significant
        const int bits_per_char = std::countr_zero(static_cast<unsigned>(base));
        twodigits accum = 0;
        int accumbits = 0;
        z.reserve(text.size() * static_cast<std::size_t>(bits_per_char) / shift + 1);
        for (std::size_t i = text.size(); i-- > 0;) {
            accum |= static_cast<twodigits>(value_of(text[i])) << accumbits;
            accumbits += bits_per_char;
            if (accumbits >= shift) {
                z.push_back(static_cast<digit>(accum & digit_mask));
                accum >>= shift;
                accumbits -= shift;
            }
        }
        if (accumbits)
            z.push_back(static_cast<digit>(accum));
    } else {
        // long_from_non_binary_base, after CPython's limit on the digits
        if (static_cast<std::int64_t>(text.size()) > max_str_digits) {
            const std::string message = "Exceeds the limit (" + std::to_string(max_str_digits)
                + " digits) for integer string conversion: value has " + std::to_string(text.size())
                + " digits; use sys.set_int_max_str_digits() to increase the limit";
            raise_kind(FaultKind::ValueError, message.c_str());
            return from_small(0);
        }
        // as many characters at a time as keep base**k below digit_base
        twodigits convmax = static_cast<twodigits>(base);
        int convwidth = 1;
        while (convmax * static_cast<twodigits>(base) < digit_base) {
            convmax *= static_cast<twodigits>(base);
            ++convwidth;
        }
        std::size_t i = 0;
        while (i < text.size()) {
            twodigits c = 0, mult = 1;
            for (int k = 0; k < convwidth && i < text.size(); ++k, ++i) {
                c = c * static_cast<twodigits>(base) + value_of(text[i]);
                mult *= static_cast<twodigits>(base);
            }
            // z = z * mult + c
            for (digit& d : z) {
                c += static_cast<twodigits>(d) * mult;
                d = static_cast<digit>(c & digit_mask);
                c >>= shift;
            }
            while (c != 0) {
                z.push_back(static_cast<digit>(c & digit_mask));
                c >>= shift;
            }
        }
    }
    return make(negative ? -1 : 1, z);
}

word from_double(double x)
{
    if (std::isinf(x)) {
        raise_kind(FaultKind::OverflowError, "cannot convert float infinity to integer");
        return from_small(0);
    }
    if (std::isnan(x)) {
        raise_kind(FaultKind::ValueError, "cannot convert float NaN to integer");
        return from_small(0);
    }
    if (x > -4611686018427387904.0 && x < 4611686018427387904.0)   // |x| < 2**62
        return from_small(static_cast<std::int64_t>(x));
    return make(x < 0 ? -1 : 1, mag_of_double(x));
}

// -- reading words -----------------------------------------------------------------------

bool to_i64(word w, std::int64_t& out)
{
    if (!is_big(w)) {
        out = is_bool(w) ? (w == true_word ? 1 : 0) : small_value(w);
        return true;
    }
    const View v(w);
    if (bit_length_mag(v.m) > 64)
        return false;
    std::uint64_t u = 0;
    for (std::size_t i = v.m.n; i-- > 0;)
        u = (u << shift) | v.m[i];
    if (v.sign > 0 ? u > static_cast<std::uint64_t>(std::numeric_limits<std::int64_t>::max()) : u > (std::uint64_t{1} << 63))
        return false;
    out = v.sign < 0 ? static_cast<std::int64_t>(0 - u) : static_cast<std::int64_t>(u);
    return true;
}

bool to_u64(word w, std::uint64_t& out)
{
    const View v(w);
    if (v.sign < 0 || bit_length_mag(v.m) > 64)
        return false;
    std::uint64_t u = 0;
    for (std::size_t i = v.m.n; i-- > 0;)
        u = (u << shift) | v.m[i];
    out = u;
    return true;
}

std::uint64_t low_bits(word w)
{
    const View v(w);
    std::uint64_t u = 0;
    for (std::size_t i = std::min<std::size_t>(v.m.n, 3); i-- > 0;)
        u = (u << shift) | v.m[i];
    return v.sign < 0 ? 0 - u : u;
}

std::int64_t as_index(word w)
{
    std::int64_t v = 0;
    if (!to_i64(w, v)) {
        raise_kind(FaultKind::IndexError, "cannot fit 'int' into an index-sized integer");
        return 0;
    }
    return v;
}

std::int64_t as_count(word w)
{
    std::int64_t v = 0;
    if (!to_i64(w, v)) {
        raise_kind(FaultKind::OverflowError, "cannot fit 'int' into an index-sized integer");
        return 0;
    }
    return v;
}

int sign(word w) { return View(w).sign; }

std::int64_t bit_length(word w)
{
    const View v(w);
    return bit_length_mag(v.m);
}

word gcd(word a, word b)
{
    const View x(a), y(b);
    const Mag g = gcd_mag(Mag(x.m.d, x.m.d + x.m.n), Mag(y.m.d, y.m.d + y.m.n));
    return make(1, g);
}

// -- arithmetic --------------------------------------------------------------------------

// Whether a result of n digits is too small for the cell r it was written in: under half of r's
// room. What keeps the value would keep the whole cell (a list of small differences of large ints),
// so it is copied to a cell of its own size.
static bool too_wide(const Big* r, std::size_t n) { return n < r->capacity / 2; }

// The n digits written in the new cell r (zeros on top allowed), of sign: r's word, or one of the
// value's own size, r given back, where that is small or much shorter than r.
static word settle_cell(Big* r, int sign, std::size_t n)
{
    const digit* z = r->digits();
    while (n > 0 && z[n - 1] == 0)
        --n;
    if (n <= 3 || too_wide(r, n)) {   // small, perhaps
        const word w = make(sign, z, n);
        snakehead::gc::release(r);
        return w;
    }
    r->size = sign < 0 ? -static_cast<std::int32_t>(n) : static_cast<std::int32_t>(n);
    return word_of(r);
}

// sa * |a| + sb * |b|, written in the result's cell
static word sum_in_cell(int sa, Span a, int sb, Span b)
{
    Big* r = new_big(std::max(a.n, b.n) + 1);
    std::size_t n = 0;
    const int sign = add_to(r->digits(), &n, sa, a, sb, b);
    return settle_cell(r, sign, n);
}

// The product of two magnitudes the schoolbook algorithm multiplies, written in its cell
static bool schoolbook(Span a, Span b)
{
    const bool same = a.d == b.d && a.n == b.n;
    return std::min(a.n, b.n) <= (same ? karatsuba_square_cutoff : karatsuba_cutoff);
}

static word product_in_cell(int sign, Span a, Span b)
{
    Big* r = new_big(a.n + b.n);
    return settle_cell(r, sign, mul_to(r->digits(), a, b));
}

word add(word a, word b)
{
    if (is_small(a) && is_small(b)) {
        const std::int64_t s = small_value(a) + small_value(b);   // |s| < 2**63: no overflow
        if (fits_small(s))
            return from_small(s);
        return from_i64(s);
    }
    const View x(a), y(b);
    if (x.m.n < stack_digits && y.m.n < stack_digits) {
        digit z[stack_digits + 1];
        std::size_t n = 0;
        const int sign = add_to(z, &n, x.sign, x.m, y.sign, y.m);
        return make(sign, z, n);
    }
    return sum_in_cell(x.sign, x.m, y.sign, y.m);
}

word sub(word a, word b)
{
    if (is_small(a) && is_small(b)) {
        const std::int64_t s = small_value(a) - small_value(b);
        if (fits_small(s))
            return from_small(s);
        return from_i64(s);
    }
    const View x(a), y(b);
    if (x.m.n < stack_digits && y.m.n < stack_digits) {
        digit z[stack_digits + 1];
        std::size_t n = 0;
        const int sign = add_to(z, &n, x.sign, x.m, -y.sign, y.m);
        return make(sign, z, n);
    }
    return sum_in_cell(x.sign, x.m, -y.sign, y.m);
}

// sign * the n digits at d, in a's cell where it is big, of the current heap and holds them
// without being too wide (add_into and the others: a is the caller's to overwrite); else as make().
static word make_into(word a, int sign, const digit* d, std::size_t n)
{
    while (n > 0 && d[n - 1] == 0)
        --n;
    if (n > 3 && is_big(a)) {
        Big* b = big_of(a);
        if (b->capacity >= n && !too_wide(b, n) && snakehead::gc::contains(snakehead::gc::current_heap(), b)) {
            std::memmove(b->digits(), d, n * sizeof(digit));
            b->size = sign < 0 ? -static_cast<std::int32_t>(n) : static_cast<std::int32_t>(n);
            return a;
        }
    }
    return make(sign, d, n);
}

// a | b in a's cell: a non-negative, b non-negative and no longer (the result a's length);
// otherwise as or_
word or_into(word a, word b)
{
    if (is_big(a) && !is_bool(b)) {
        Big* r = big_of(a);
        const View y(b);
        if (r->size > 0 && y.sign >= 0 && y.m.n <= static_cast<std::size_t>(r->size)
            && snakehead::gc::contains(snakehead::gc::current_heap(), r)) {
            digit* z = r->digits();
            for (std::size_t i = 0; i < y.m.n; ++i)
                z[i] |= y.m.d[i];
            return a;
        }
    }
    return or_(a, b);
}

word copy(word a)
{
    const View x(a);
    return make(x.sign, x.m.d, x.m.n);
}

// sa * |a| + sb * |b| for the word w of a (add_into): in its cell where that has the room and is
// not too wide (the caller gives w's cell back where the result is another)
static word sum_into(word w, int sa, Span a, int sb, Span b)
{
    Big* r = big_of(w);
    if (r->capacity <= std::max(a.n, b.n) || !snakehead::gc::contains(snakehead::gc::current_heap(), r))
        return sum_in_cell(sa, a, sb, b);
    std::size_t n = 0;
    const int sign = add_to(r->digits(), &n, sa, a, sb, b);
    if (n <= 3 || too_wide(r, n))
        return make(sign, r->digits(), n);
    r->size = sign < 0 ? -static_cast<std::int32_t>(n) : static_cast<std::int32_t>(n);
    return w;
}

word add_into(word a, word b)
{
    if (!is_big(a))
        return add(a, b);
    const View x(a), y(b);
    if (x.m.n < stack_digits && y.m.n < stack_digits) {
        digit z[stack_digits + 1];
        std::size_t n = 0;
        const int sign = add_to(z, &n, x.sign, x.m, y.sign, y.m);
        return make_into(a, sign, z, n);
    }
    return sum_into(a, x.sign, x.m, y.sign, y.m);
}

word sub_into(word a, word b)
{
    if (!is_big(a))
        return sub(a, b);
    const View x(a), y(b);
    if (x.m.n < stack_digits && y.m.n < stack_digits) {
        digit z[stack_digits + 1];
        std::size_t n = 0;
        const int sign = add_to(z, &n, x.sign, x.m, -y.sign, y.m);
        return make_into(a, sign, z, n);
    }
    return sum_into(a, x.sign, x.m, -y.sign, y.m);
}

word mul_into(word a, word b)
{
    if (!is_big(a))
        return mul(a, b);
    const View x(a), y(b);
    if (y.sign == 0)
        return from_small(0);
    if (x.m.n < stack_digits && y.m.n < stack_digits) {
        digit z[2 * stack_digits];
        return make_into(a, x.sign * y.sign, z, mul_to(z, x.m, y.m));
    }
    if (schoolbook(x.m, y.m))
        return product_in_cell(x.sign * y.sign, x.m, y.m);
    const Mag m = mul_mag(x.m, y.m);
    return make_into(a, x.sign * y.sign, m.data(), m.size());
}

word mul(word a, word b)
{
    const View x(a), y(b);
    if (x.sign == 0 || y.sign == 0)
        return from_small(0);
    if (x.m.n < stack_digits && y.m.n < stack_digits) {
        digit z[2 * stack_digits];
        return make(x.sign * y.sign, z, mul_to(z, x.m, y.m));
    }
    if (schoolbook(x.m, y.m))
        return product_in_cell(x.sign * y.sign, x.m, y.m);
    return make(x.sign * y.sign, mul_mag(x.m, y.m));
}

word neg(word a)
{
    if (is_small(a) && a != from_small(small_min))
        return from_small(-small_value(a));
    const View x(a);
    return make(-x.sign, x.m.d, x.m.n);
}

word abs(word a)
{
    const View x(a);
    return make(1, x.m.d, x.m.n);
}

word invert(word a)
{
    // ~a is -a - 1
    if (is_small(a))
        return from_small(~small_value(a));
    return sub(neg(a), from_small(1));
}

word and_(word a, word b) { return bitwise(a, b, BitOp::And); }
word or_(word a, word b) { return bitwise(a, b, BitOp::Or); }
word xor_(word a, word b) { return bitwise(a, b, BitOp::Xor); }

// a // b into *quo and a % b into *rem, each where it is not null: a quotient or a remainder
// nobody reads is not made
static void divmod_words(word a, word b, word* quo, word* rem)
{
    const View x(a), y(b);
    if (y.sign == 0) {
        raise_zero_division();
        if (rem != nullptr)
            *rem = from_small(0);
        if (quo != nullptr)
            *quo = from_small(0);
        return;
    }
    if (is_small(a) && is_small(b)) {
        // both below 2**62 in magnitude: C++'s division cannot overflow
        const std::int64_t p = small_value(a), q = small_value(b);
        std::int64_t d = p / q, m = p % q;
        if (m != 0 && ((m < 0) != (q < 0))) {
            d -= 1;
            m += q;
        }
        if (rem != nullptr)
            *rem = from_small(m);
        if (quo != nullptr)
            *quo = from_i64(d);   // small_min // -1 leaves the small range
        return;
    }
    if (x.m.n < stack_digits && y.m.n < stack_digits) {
        digit q[stack_digits + 1], r[stack_digits + 1];
        std::size_t nq = 0, nr = 0;
        const int sr = fdivmod_to(quo != nullptr ? q : nullptr, &nq, r, &nr, x.sign, x.m, y.sign, y.m);
        if (rem != nullptr)
            *rem = make(sr, r, nr);
        if (quo != nullptr)
            *quo = make(x.sign * y.sign, q, nq);
        return;
    }
    if (x.sign * y.sign >= 0 && cmp_mag(x.m, y.m) < 0) {   // 0 and a itself
        if (rem != nullptr)
            *rem = make(x.sign, x.m.d, x.m.n);
        if (quo != nullptr)
            *quo = from_small(0);
        return;
    }
    Num q, r;
    num_fdivmod(x.sign, x.m, y.sign, y.m, q, r);
    if (rem != nullptr)
        *rem = make(r);
    if (quo != nullptr)
        *quo = make(q);
}

word divmod(word a, word b, word* rem)
{
    word q = from_small(0);
    divmod_words(a, b, &q, rem);
    return q;
}

word floordiv(word a, word b) { return divmod(a, b, nullptr); }

word mod(word a, word b)
{
    word r = from_small(0);
    divmod_words(a, b, nullptr, &r);
    return r;
}

word lshift(word a, word n)
{
    const View c(n);
    if (c.sign < 0) {
        raise_kind(FaultKind::ValueError, "negative shift count");
        return from_small(0);
    }
    const View x(a);
    if (x.sign == 0)
        return from_small(0);
    std::int64_t count = 0;
    if (!to_i64(n, count)) {
        raise_kind(FaultKind::OverflowError, "too many digits in integer");
        return from_small(0);
    }
    // a result of more than 3 digits is big: shifted straight into its cell
    const std::uint64_t digits = static_cast<std::uint64_t>(count) / shift;
    const int bits = static_cast<int>(static_cast<std::uint64_t>(count) % shift);
    if (x.m.n + digits > 3) {
        if (digits >= max_digits - x.m.n - 1)
            out_of_memory();
        const std::size_t n = x.m.n + static_cast<std::size_t>(digits) + 1;
        Big* r = new_big(n);
        digit* z = r->digits();
        std::memset(z, 0, static_cast<std::size_t>(digits) * sizeof(digit));
        z[n - 1] = v_lshift(z + digits, x.m.d, x.m.n, bits);
        const std::size_t used = z[n - 1] == 0 ? n - 1 : n;
        r->size = x.sign < 0 ? -static_cast<std::int32_t>(used) : static_cast<std::int32_t>(used);
        return word_of(r);
    }
    return make(x.sign, shl_mag(x.m, static_cast<std::uint64_t>(count)));
}

word rshift(word a, word n)
{
    const View c(n);
    if (c.sign < 0) {
        raise_kind(FaultKind::ValueError, "negative shift count");
        return from_small(0);
    }
    const View x(a);
    std::int64_t count = 0;
    if (!to_i64(n, count))
        return from_small(x.sign < 0 ? -1 : 0);
    if (is_small(a) && count < 64)
        return from_small(small_value(a) >> count);   // arithmetic: rounds toward minus infinity
    bool lost = false;
    Mag q = shr_mag(x.m, static_cast<std::uint64_t>(count), &lost);
    if (x.sign < 0 && lost) {
        const digit one = 1;
        q = x_add(span(q), Span{&one, 1});
    }
    return make(x.sign, q);
}

word pow(word a, word n)
{
    const View x(a), e(n);
    if (e.sign == 0)
        return from_small(1);
    if (x.sign == 0 || (x.m.n == 1 && x.m[0] == 1)) {
        // 0 ** n, 1 ** n, (-1) ** n: any exponent, big ones too
        if (x.sign < 0 && (e.m[0] & 1) == 0)
            return from_small(1);
        return from_small(x.sign);
    }
    std::int64_t k = 0;
    if (!to_i64(n, k))
        out_of_memory();
    // the result has about bit_length(a) * k bits: past what a Big holds, the heap runs out
    const std::int64_t bits = bit_length_mag(x.m);
    if (k > static_cast<std::int64_t>(max_digits) * shift / bits)
        out_of_memory();
    Num base = num_of(x), z{1, Mag{1}};
    // right to left: z *= base for each set bit, base squared between
    for (std::uint64_t left = static_cast<std::uint64_t>(k);;) {
        if (left & 1)
            z = num_mul(z, base);
        left >>= 1;
        if (left == 0)
            break;
        base = num_mul(base, base);
    }
    return make(z);
}

word pow_mod(word a, word n, word m)
{
    const View vm(m);
    if (vm.sign == 0) {
        raise_kind(FaultKind::ValueError, "pow() 3rd argument cannot be 0");
        return from_small(0);
    }
    const bool negative_output = vm.sign < 0;
    const Num c{1, Mag(vm.m.d, vm.m.d + vm.m.n)};
    if (is_one(c))
        return from_small(0);
    const View va(a), vn(n);
    Num base = num_of(va);
    Num e{vn.sign < 0 ? 1 : vn.sign, Mag(vn.m.d, vn.m.d + vn.m.n)};
    if (vn.sign < 0) {
        // long_invmod: the inverse of base modulo c, by Euclid's algorithm
        Num x = base, y = c, b{1, Mag{1}}, d{};
        while (y.sign != 0) {
            Num q, r;
            num_fdivmod(x, y, q, r);
            x = std::move(y);
            y = std::move(r);
            Num s = num_sub(b, num_mul(q, d));
            b = std::move(d);
            d = std::move(s);
        }
        if (!is_one(x)) {
            raise_kind(FaultKind::ValueError, "base is not invertible for the given modulus");
            return from_small(0);
        }
        base = std::move(b);
    }
    if (base.sign < 0 || base.m.size() > c.m.size())
        base = num_mod(base, c);
    // left to right over the exponent's bits, reduced after each product
    Num z{1, Mag{1}};
    for (std::int64_t i = bit_length_mag(e.s()); i-- > 0;) {
        z = num_mod(num_mul(z, z), c);
        if ((e.m[static_cast<std::size_t>(i / shift)] >> (i % shift)) & 1)
            z = num_mod(num_mul(z, base), c);
    }
    if (negative_output && z.sign != 0)
        z = num_sub(z, c);
    return make(z);
}

// -- comparison, hash, float -------------------------------------------------------------

int compare(word a, word b)
{
    if (!is_big(a) && !is_big(b)) {
        const std::int64_t x = is_bool(a) ? (a == true_word) : small_value(a);
        const std::int64_t y = is_bool(b) ? (b == true_word) : small_value(b);
        return x < y ? -1 : x > y ? 1 : 0;
    }
    const View x(a), y(b);
    if (x.sign != y.sign)
        return x.sign < y.sign ? -1 : 1;
    const int c = cmp_mag(x.m, y.m);
    return x.sign < 0 ? -c : c;
}

int compare_i64(word a, std::int64_t b) { return compare(a, from_i64(b)); }
int compare_u64(word a, std::uint64_t b) { return compare(a, from_u64(b)); }

int compare_double(word a, double x)
{
    if (std::isnan(x))
        return 2;
    if (std::isinf(x))
        return x > 0 ? -1 : 1;
    const View v(a);
    const int xs = x < 0 ? -1 : x > 0 ? 1 : 0;
    if (v.sign != xs) {
        // a zero x with a fraction (0.5) still has the sign of x
        return v.sign < xs ? -1 : 1;
    }
    if (v.sign == 0)
        return 0;
    // the same sign: compare magnitudes, the integer part first, then the fraction
    const double t = std::trunc(x);
    const Mag xm = mag_of_double(x);
    int c = cmp_mag(v.m, span(xm));
    if (c == 0 && t != x)
        c = -1;   // |a| == |trunc(x)| < |x|
    return v.sign < 0 ? -c : c;
}

std::int64_t hash(word a)
{
    constexpr int hash_bits = 61;
    constexpr std::uint64_t modulus = (std::uint64_t{1} << hash_bits) - 1;
    const View v(a);
    std::uint64_t x = 0;
    for (std::size_t i = v.m.n; i-- > 0;) {
        // x * 2**shift modulo 2**61 - 1 is a rotation of x's 61 bits
        x = ((x << shift) & modulus) | (x >> (hash_bits - shift));
        x += v.m[i];
        if (x >= modulus)
            x -= modulus;
    }
    if (v.sign < 0)
        x = 0 - x;
    if (x == static_cast<std::uint64_t>(-1))
        x = static_cast<std::uint64_t>(-2);
    return static_cast<std::int64_t>(x);
}

bool fits_double(word a, double& out)
{
    if (!is_big(a)) {
        out = static_cast<double>(is_bool(a) ? (a == true_word) : small_value(a));   // correctly rounded
        return true;
    }
    const View v(a);
    std::int64_t e = 0;
    const double x = frexp_mag(v.m, e);
    if (e > DBL_MAX_EXP)
        return false;
    const double r = std::ldexp(x, static_cast<int>(e));
    out = v.sign < 0 ? -r : r;
    return true;
}

double to_double(word a)
{
    double r = 0.0;
    if (!fits_double(a, r))
        raise_kind(FaultKind::OverflowError, "int too large to convert to float");
    return r;
}

// long_true_divide
double truediv(word aw, word bw)
{
    const View va(aw), vb(bw);
    Span a = va.m, b = vb.m;
    const bool negate = (va.sign < 0) != (vb.sign < 0);
    if (b.n == 0) {
        raise_zero_division();
        return 0.0;
    }
    if (a.n == 0)
        return negate ? -0.0 : 0.0;
    constexpr std::size_t mant_dig_digits = DBL_MANT_DIG / shift;
    constexpr int mant_dig_bits = DBL_MANT_DIG % shift;
    const auto exact = [](Span s) {
        return s.n <= mant_dig_digits || (s.n == mant_dig_digits + 1 && s[mant_dig_digits] >> mant_dig_bits == 0);
    };
    if (exact(a) && exact(b)) {
        // both exactly representable: one correctly rounded division
        double da = a[a.n - 1], db = b[b.n - 1];
        for (std::size_t i = a.n - 1; i-- > 0;)
            da = da * digit_base + a[i];
        for (std::size_t i = b.n - 1; i-- > 0;)
            db = db * digit_base + b[i];
        const double r = da / db;
        return negate ? -r : r;
    }
    const std::int64_t diff = static_cast<std::int64_t>(a.n) * shift + bit_length_digit(a[a.n - 1])
                            - (static_cast<std::int64_t>(b.n) * shift + bit_length_digit(b[b.n - 1]));
    if (diff > DBL_MAX_EXP) {
        raise_kind(FaultKind::OverflowError, "integer division result too large for a float");
        return 0.0;
    }
    if (diff < DBL_MIN_EXP - DBL_MANT_DIG - 1)
        return negate ? -0.0 : 0.0;
    const std::int64_t sh = std::max<std::int64_t>(diff, DBL_MIN_EXP) - DBL_MANT_DIG - 2;
    bool inexact = false;
    Mag x;
    if (sh <= 0) {
        x = shl_mag(a, static_cast<std::uint64_t>(-sh));
    } else {
        x = shr_mag(a, static_cast<std::uint64_t>(sh), &inexact);
    }
    // x //= b, inexact if the remainder is not zero
    Mag q, r;
    divrem_mag(span(x), b, q, r);
    if (!r.empty())
        inexact = true;
    x = std::move(q);
    std::size_t x_size = x.size();
    const std::int64_t x_bits = static_cast<std::int64_t>(x_size - 1) * shift + bit_length_digit(x[x_size - 1]);
    const std::int64_t extra_bits = std::max<std::int64_t>(x_bits, DBL_MIN_EXP - sh) - DBL_MANT_DIG;
    // round the low digit in place, half to even
    const digit mask = digit{1} << (extra_bits - 1);
    digit low = x[0] | static_cast<digit>(inexact);
    if ((low & mask) && (low & (3U * mask - 1U)))
        low += mask;
    x[0] = low & ~(2U * mask - 1U);
    double dx = x[--x_size];
    while (x_size > 0)
        dx = dx * digit_base + x[--x_size];
    if (sh + x_bits >= DBL_MAX_EXP && (sh + x_bits > DBL_MAX_EXP || dx == std::ldexp(1.0, static_cast<int>(x_bits)))) {
        raise_kind(FaultKind::OverflowError, "integer division result too large for a float");
        return 0.0;
    }
    const double result = std::ldexp(dx, static_cast<int>(sh));
    return negate ? -result : result;
}

// -- text --------------------------------------------------------------------------------

std::string to_decimal(word w)
{
    if (!is_big(w))
        return std::to_string(is_bool(w) ? (w == true_word) : small_value(w));
    const View v(w);
    const std::size_t size_a = v.m.n;
    // the quick bound before the work: 10/3 > log2(10), so this many digits is too many
    constexpr std::int64_t threshold = 640;   // _PY_LONG_MAX_STR_DIGITS_THRESHOLD
    if (static_cast<std::int64_t>(size_a) >= 10 * threshold / (3 * shift) + 2
        && max_str_digits / (3 * shift) <= (static_cast<std::int64_t>(size_a) - 11) / 10) {
        raise_kind(FaultKind::ValueError, exceeds_to_str().c_str());
        return std::string();
    }
    // base 10**9 digits (Knuth 4.4, method 1b)
    constexpr int d = (33 * decimal_shift) / (10 * shift - 33 * decimal_shift);
    Mag pout(1 + size_a + size_a / d, 0);
    std::size_t size = 0;
    for (std::size_t i = size_a; i-- > 0;) {
        digit hi = v.m[i];
        for (std::size_t j = 0; j < size; j++) {
            const twodigits z = static_cast<twodigits>(pout[j]) << shift | hi;
            hi = static_cast<digit>(z / decimal_base);
            pout[j] = static_cast<digit>(z - static_cast<twodigits>(hi) * decimal_base);
        }
        while (hi) {
            pout[size++] = hi % decimal_base;
            hi /= decimal_base;
        }
    }
    if (size == 0)
        pout[size++] = 0;
    // the exact length
    std::int64_t length = 1 + static_cast<std::int64_t>(size - 1) * decimal_shift;
    for (digit tenpow = 10, rem = pout[size - 1]; rem >= tenpow && tenpow < decimal_base; tenpow *= 10)
        ++length;
    if (length > max_str_digits) {
        raise_kind(FaultKind::ValueError, exceeds_to_str().c_str());
        return std::string();
    }
    std::string out(static_cast<std::size_t>(length) + (v.sign < 0 ? 1 : 0), '0');
    char* p = out.data() + out.size();
    std::size_t i = 0;
    for (; i < size - 1; i++) {
        digit rem = pout[i];
        for (int j = 0; j < decimal_shift; j++) {
            *--p = static_cast<char>('0' + rem % 10);
            rem /= 10;
        }
    }
    digit rem = pout[i];
    do {
        *--p = static_cast<char>('0' + rem % 10);
        rem /= 10;
    } while (rem != 0);
    if (v.sign < 0)
        *--p = '-';
    return out;
}

// long_format_binary
std::string to_base(word w, int base, bool prefix)
{
    const View v(w);
    const int bits = base == 16 ? 4 : base == 8 ? 3 : 1;
    std::string out;
    if (v.m.n == 0) {
        out = "0";
    } else {
        twodigits accum = 0;
        int accumbits = 0;
        for (std::size_t i = 0; i < v.m.n; ++i) {
            accum |= static_cast<twodigits>(v.m[i]) << accumbits;
            accumbits += shift;
            do {
                const int c = static_cast<int>(accum & static_cast<twodigits>(base - 1));
                out += static_cast<char>(c < 10 ? '0' + c : 'a' + c - 10);
                accumbits -= bits;
                accum >>= bits;
            } while (i < v.m.n - 1 ? accumbits >= bits : accum > 0);
        }
    }
    if (prefix)
        out += base == 16 ? "x0" : base == 8 ? "o0" : "b0";
    if (v.sign < 0)
        out += '-';
    std::reverse(out.begin(), out.end());
    return out;
}

}  // namespace snakehead::bigint

namespace snakehead::detail {

std::int64_t big_to_i64(bigint::word w)
{
    std::int64_t v = 0;
    if (bigint::to_i64(w, v))
        return v;
    fault(FaultKind::OverflowError, "Python int too large to convert to C ssize_t");
}

double big_to_float(bigint::word w)
{
    double r = 0.0;
    if (!bigint::fits_double(w, r)) [[unlikely]]
        fault(FaultKind::OverflowError, "int too large to convert to float");
    return r;
}

std::int64_t big_to_index(bigint::word w)
{
    std::int64_t v = 0;
    if (bigint::to_i64(w, v))
        return v;
    fault(FaultKind::IndexError, "cannot fit 'int' into an index-sized integer");
}

std::int64_t big_to_count(bigint::word w)
{
    std::int64_t v = 0;
    if (bigint::to_i64(w, v))
        return v;
    fault(FaultKind::OverflowError, "cannot fit 'int' into an index-sized integer");
}

bigint::word big_lshift(bigint::word a, bigint::word n)
{
    const bigint::word r = bigint::lshift(a, n);
    onward_if_raised();
    return r;
}

double big_truediv(bigint::word a, bigint::word b)
{
    const double r = bigint::truediv(a, b);
    onward_if_raised();
    return r;
}

void range_unsound(Int v, std::int64_t lo, std::int64_t hi, int line)
{
    std::string text = "a range the compiler proved does not hold (--assert-ranges): line " + std::to_string(line) + ", ";
    std::int64_t x = 0;
#if SNAKEHEAD_BIGINT
    const bool fits = v.is_small() ? (x = v.value(), true) : bigint::to_i64(v.word(), x);
#else
    const bool fits = (x = v.value(), true);
#endif
    text += fits ? std::to_string(x) : std::string("a value past 64 bits");
    text += " is not in [" + std::to_string(lo) + ", " + std::to_string(hi) + "]";
    fatal(Fatal::host_contract, text.c_str());   // the runtime's (the compiler's) invariant broke
}

#if SNAKEHEAD_BIGINT
// A big integer nothing holds any more, given back to the collector at once (int.hpp drop()).
void release_big(bigint::word w) noexcept { snakehead::gc::release(bigint::big_of(w)); }

bigint::word own_op(bigint::word a, bigint::word b, OwnOp op, unsigned owned) noexcept
{
    const bool into = (owned & 1) != 0 && bigint::is_big(a);   // the result in a's cell where it fits
    bigint::word r = 0;
    switch (op) {
    case OwnOp::Add: r = into ? bigint::add_into(a, b) : bigint::add(a, b); break;
    case OwnOp::Sub: r = into ? bigint::sub_into(a, b) : bigint::sub(a, b); break;
    case OwnOp::Mul: r = into ? bigint::mul_into(a, b) : bigint::mul(a, b); break;
    case OwnOp::Or: r = into ? bigint::or_into(a, b) : bigint::or_(a, b); break;
    case OwnOp::And: r = bigint::and_(a, b); break;
    case OwnOp::Xor: r = bigint::xor_(a, b); break;
    }
    if ((owned & 1) != 0)
        drop(Int::of_word(a), Int::of_word(r));
    if ((owned & 2) != 0)
        drop(Int::of_word(b), Int::of_word(r));
    return r;
}
#endif

}  // namespace snakehead::detail
