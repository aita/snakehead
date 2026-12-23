// SPDX-License-Identifier: MIT AND PSF-2.0
// The runtime's C core, bigint: Python's int of any size behind the tagged word
// (snakehead/core/bigint.h; docs/design/integers.md, task I1).
//
// Adapted from CPython 3.14's Objects/longobject.c: x_add, x_sub, x_mul (with its squaring),
// k_mul and k_lopsided_mul, v_iadd, v_isub, v_lshift, v_rshift, inplace_divrem1, x_divrem,
// long_hash, long_true_divide, PyLong_FromDouble,
// long_to_decimal_string_internal (with its 4300-digit checks), long_format_binary,
// long_from_binary_base and long_from_non_binary_base's checks, long_invmod and long_pow's
// handling of a modulus, long_rshift1, long_bitwise and _PyLong_GCD; and Lib/_pylong.py's
// _divmod_pos, _div2n1n and _div3n2n (the recursive division). Copyright (c) 2001 Python Software
// Foundation; All Rights Reserved. Used under the PSF License Agreement, with the rest of
// CPython's LICENSE (snakehead/runtime/LICENSE-CPYTHON). Changes: spans of digits in place of
// int objects, the result made a word at the end (small, or a cell of the collector's heap);
// scratch digits on the stack or in one block, Karatsuba's products written where they belong;
// the recursive division over whole digits, in place; errors returned as a snk_status; no
// interrupt checks (SIGCHECK); the power by plain left-to-right squaring, not CPython's windows
// (the same values); the decimal conversion always quadratic (CPython switches to _pylong above
// 1000 digits: the 4300-digit limit bounds it); a string's syntax checked by the caller.
#include "snakehead/core/bigint.h"

#include <float.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#if defined(_MSC_VER) && !defined(__clang__)
#include <intrin.h>
#endif

typedef snk_word word;
typedef snk_digit digit;
typedef uint64_t twodigits;
typedef int64_t stwodigits;

#define SHIFT SNK_DIGIT_BITS
#define BASE ((digit)1 << SHIFT)
#define MASK (BASE - 1)

// the cut-offs of CPython's algorithms
#define KARATSUBA_CUTOFF 70
#define KARATSUBA_SQUARE_CUTOFF (2 * KARATSUBA_CUTOFF)
#define DECIMAL_BASE 1000000000u   // 10**9: nine decimal digits a part
#define DECIMAL_SHIFT 9
// Operands under it compute on the stack (its size is KARATSUBA_CUTOFF at most: mul_school).
#define STACK_DIGITS 64
_Static_assert(STACK_DIGITS <= KARATSUBA_CUTOFF, "products on the stack are the schoolbook algorithm's");
_Static_assert(sizeof(snk_big) <= SNK_BIG_HEADER, "the digits start after the header");

// The most digits a cell holds: its signed count is 32 bits, and its size in bytes a size_t.
#define MAX_DIGITS \
    ((SIZE_MAX - 64) / sizeof(digit) < (size_t)INT32_MAX ? (SIZE_MAX - 64) / sizeof(digit) : (size_t)INT32_MAX)

static size_t min_size(size_t a, size_t b) { return a < b ? a : b; }
static size_t max_size(size_t a, size_t b) { return a > b ? a : b; }

// -- the word ----------------------------------------------------------------------------

#define SMALL_MIN (-((int64_t)1 << 62))
#define SMALL_MAX (((int64_t)1 << 62) - 1)
#define FALSE_WORD ((word)3)
#define TRUE_WORD ((word)7)
#define ZERO ((word)0)

static bool is_small(word w) { return (w & 1) == 0; }
static bool both_small(word a, word b) { return ((a | b) & 1) == 0; }
static bool is_big(word w) { return (w & 3) == 1; }
static bool is_bool(word w) { return w == FALSE_WORD || w == TRUE_WORD; }
static bool fits_small(int64_t v) { return v >= SMALL_MIN && v <= SMALL_MAX; }
static word from_small(int64_t v) { return (word)((uint64_t)v << 1); }
static int64_t small_value(word w) { return w >> 1; }   // (every compiler here shifts arithmetically)
static int64_t value_of(word w) { return is_bool(w) ? w == TRUE_WORD : small_value(w); }   // w not big
static snk_big* big_of(word w) { return (snk_big*)(uintptr_t)(uint64_t)(w - 1); }
static word word_of(const snk_big* b) { return (word)(uintptr_t)b + 1; }
static void set_size(snk_big* b, int sign, size_t n) { b->size = sign < 0 ? -(int32_t)n : (int32_t)n; }

static int bit_length_digit(digit x)
{
#if defined(_MSC_VER) && !defined(__clang__)
    unsigned long at;
    return _BitScanReverse(&at, x) ? (int)at + 1 : 0;
#else
    return x == 0 ? 0 : 32 - __builtin_clz(x);
#endif
}

// -- digits ------------------------------------------------------------------------------

typedef struct span {
    const digit* d;
    size_t n;
} span;

static size_t trim(const digit* d, size_t n)
{
    while (n > 0 && d[n - 1] == 0)
        --n;
    return n;
}

// Scratch digits: the caller's own `small` where they fit, or a block to give back.
static digit* scratch_new(digit* small, size_t room, size_t n)
{
    if (n <= room)
        return small;
    if (n > MAX_DIGITS)
        snk_rt_out_of_memory();
    digit* p = (digit*)malloc(n * sizeof(digit));
    if (p == NULL)
        snk_rt_out_of_memory();
    return p;
}
static void scratch_free(digit* small, digit* p)
{
    if (p != small)
        free(p);
}

// A magnitude outside the heap that grows: what a power, a gcd and an inverse compute with.
typedef struct mag {
    digit* d;
    size_t n;
    size_t room;
} mag;

static span mag_span(const mag* m) { return (span){m->d, m->n}; }
static void mag_free(mag* m) { free(m->d); }
static void mag_swap(mag* a, mag* b)
{
    const mag t = *a;
    *a = *b;
    *b = t;
}
// Room for n digits, whatever it held; not null, for none either.
static digit* mag_room(mag* m, size_t n)
{
    n = max_size(n, 1);
    if (n > m->room) {
        free(m->d);
        m->d = scratch_new(NULL, 0, n);
        m->room = n;
    }
    return m->d;
}
static void mag_set(mag* m, span a)
{
    if (a.n != 0)
        memcpy(mag_room(m, a.n), a.d, a.n * sizeof(digit));
    m->n = a.n;
}

// A word read as a sign and a magnitude; a small word's digits are kept in the view itself, so
// a view is not copied.
typedef struct view {
    int sign;
    span m;
    digit buf[3];
} view;

static void view_word(view* v, word w)
{
    if (is_big(w)) {
        snk_big* b = big_of(w);
        v->sign = b->size < 0 ? -1 : 1;
        v->m.d = snk_big_digits(b);
        v->m.n = (size_t)(b->size < 0 ? -(int64_t)b->size : b->size);
        return;
    }
    const int64_t x = value_of(w);
    v->sign = x < 0 ? -1 : x > 0 ? 1 : 0;
    uint64_t u = x < 0 ? 0 - (uint64_t)x : (uint64_t)x;
    size_t n = 0;
    while (u != 0) {
        v->buf[n++] = (digit)(u & MASK);
        u >>= SHIFT;
    }
    v->m.d = v->buf;
    v->m.n = n;
}

// A new cell with room for n digits, for an operation that writes its result there itself.
static snk_big* new_cell(size_t n)
{
    if (n > MAX_DIGITS)
        snk_rt_out_of_memory();
    return snk_rt_big_new(n);
}

// The word of sign * m: small when it fits, else a new cell.
static word make(int sign, const digit* d, size_t n)
{
    n = trim(d, n);
    if (n == 0)
        return ZERO;
    if (n < 3 || (n == 3 && d[2] <= 4)) {   // below 2**63: the value fits a uint64 first
        uint64_t u = 0;
        for (size_t i = n; i-- > 0;)
            u = (u << SHIFT) | d[i];
        // magnitudes up to 2**62 - 1, and 2**62 for a negative value
        if (u < ((uint64_t)1 << 62) || (sign < 0 && u == ((uint64_t)1 << 62)))
            return from_small((int64_t)(sign < 0 ? 0 - u : u));
    }
    snk_big* b = new_cell(n);
    set_size(b, sign, n);
    memcpy(snk_big_digits(b), d, n * sizeof(digit));
    return word_of(b);
}

static word make_span(int sign, span m) { return make(sign, m.d, m.n); }

// sign * the n digits at d, in a's cell where it is big, of the current heap and holds them
// (snk_int_add_into and the others: a is the caller's to overwrite); else as make().
static word make_into(word a, int sign, const digit* d, size_t n)
{
    n = trim(d, n);
    if (n > 3 && is_big(a)) {
        snk_big* b = big_of(a);
        if (b->capacity >= n && snk_rt_big_owned(b)) {
            memmove(snk_big_digits(b), d, n * sizeof(digit));
            set_size(b, sign, n);
            return a;
        }
    }
    return make(sign, d, n);
}

// The n digits written in the new cell r (zeros on top allowed), of sign: r's word, or a small
// one where the value is small, r given back.
static word settle_cell(snk_big* r, int sign, size_t n)
{
    const digit* z = snk_big_digits(r);
    n = trim(z, n);
    if (n <= 3) {   // small, perhaps
        const word w = make(sign, z, n);
        snk_rt_big_release(r);
        return w;
    }
    set_size(r, sign, n);
    return word_of(r);
}

// -- magnitudes (longobject.c) ------------------------------------------------------------

static int cmp_digits(const digit* a, const digit* b, size_t n)
{
    for (size_t i = n; i-- > 0;)
        if (a[i] != b[i])
            return a[i] < b[i] ? -1 : 1;
    return 0;
}

static int cmp_mag(span a, span b)
{
    if (a.n != b.n)
        return a.n < b.n ? -1 : 1;
    return cmp_digits(a.d, b.d, a.n);
}

static int64_t bit_length_mag(span a)
{
    if (a.n == 0)
        return 0;
    return (int64_t)(a.n - 1) * SHIFT + bit_length_digit(a.d[a.n - 1]);
}

// x_add: |a| + |b| into z (a digit more than the longer; it may be a's own or b's): the digits'
// count, no zero on top
static size_t x_add(digit* z, span a, span b)
{
    if (a.n < b.n) {
        const span t = a;
        a = b;
        b = t;
    }
    digit carry = 0;
    size_t i = 0;
    for (; i < b.n; ++i) {
        carry += a.d[i] + b.d[i];
        z[i] = carry & MASK;
        carry >>= SHIFT;
    }
    for (; i < a.n; ++i) {
        carry += a.d[i];
        z[i] = carry & MASK;
        carry >>= SHIFT;
    }
    z[i] = carry;
    return trim(z, a.n + 1);
}

// x_sub: |a| - |b| for |a| >= |b| into z (a.n digits; it may be a's own or b's): the digits' count
static size_t x_sub(digit* z, span a, span b)
{
    digit borrow = 0;
    size_t i = 0;
    for (; i < b.n; ++i) {
        borrow = a.d[i] - b.d[i] - borrow;
        z[i] = borrow & MASK;
        borrow >>= SHIFT;
        borrow &= 1;   // keep only one sign bit
    }
    for (; i < a.n; ++i) {
        borrow = a.d[i] - borrow;
        z[i] = borrow & MASK;
        borrow >>= SHIFT;
        borrow &= 1;
    }
    return trim(z, a.n);
}

// sa * |a| + sb * |b| into z (a digit more than the longer of the two; it may be a's own or
// b's): the result's sign, its count in *n.
SNK_FORCE_INLINE int add_signed(digit* z, size_t* n, int sa, span a, int sb, span b)
{
    if (sa == 0) {
        if (b.n != 0)
            memmove(z, b.d, b.n * sizeof(digit));
        *n = b.n;
        return sb;
    }
    if (sb == 0) {
        memmove(z, a.d, a.n * sizeof(digit));
        *n = a.n;
        return sa;
    }
    if (sa == sb) {
        *n = x_add(z, a, b);
        return sa;
    }
    const int c = cmp_mag(a, b);
    if (c == 0) {
        *n = 0;
        return 0;
    }
    *n = c > 0 ? x_sub(z, a, b) : x_sub(z, b, a);
    return c > 0 ? sa : sb;
}

// v_iadd: x[0:m] += y[0:n], m >= n; the carry out
static digit v_iadd(digit* x, size_t m, const digit* y, size_t n)
{
    digit carry = 0;
    size_t i = 0;
    for (; i < n; ++i) {
        carry += x[i] + y[i];
        x[i] = carry & MASK;
        carry >>= SHIFT;
    }
    for (; carry && i < m; ++i) {
        carry += x[i];
        x[i] = carry & MASK;
        carry >>= SHIFT;
    }
    return carry;
}

// v_isub: x[0:m] -= y[0:n], m >= n; the borrow out
static digit v_isub(digit* x, size_t m, const digit* y, size_t n)
{
    digit borrow = 0;
    size_t i = 0;
    for (; i < n; ++i) {
        borrow = x[i] - y[i] - borrow;
        x[i] = borrow & MASK;
        borrow >>= SHIFT;
        borrow &= 1;
    }
    for (; borrow && i < m; ++i) {
        borrow = x[i] - borrow;
        x[i] = borrow & MASK;
        borrow >>= SHIFT;
        borrow &= 1;
    }
    return borrow;
}

// v_lshift: z[0:m] = a[0:m] << d (0 <= d < SHIFT); the bits shifted out at the top
static digit v_lshift(digit* z, const digit* a, size_t m, int d)
{
    digit carry = 0;
    for (size_t i = 0; i < m; ++i) {
        const twodigits acc = (twodigits)a[i] << d | carry;
        z[i] = (digit)acc & MASK;
        carry = (digit)(acc >> SHIFT);
    }
    return carry;
}

// v_rshift: z[0:m] = a[0:m] >> d (0 <= d < SHIFT); the bits shifted out at the bottom
static digit v_rshift(digit* z, const digit* a, size_t m, int d)
{
    digit carry = 0;
    const digit mask = ((digit)1 << d) - 1U;
    for (size_t i = m; i-- > 0;) {
        const twodigits acc = (twodigits)carry << SHIFT | a[i];
        carry = (digit)acc & mask;
        z[i] = (digit)(acc >> d);
    }
    return carry;
}

// -- products ----------------------------------------------------------------------------

static bool same_digits(span a, span b) { return a.d == b.d && a.n == b.n; }

// x_mul: grade-school multiplication, squaring when a and b are the same digits (HAC 14.16),
// into z (a.n + b.n digits, whatever they hold, every one written)
static void x_mul(digit* restrict z, span a, span b)
{
    if (same_digits(a, b)) {
        memset(z, 0, (a.n + b.n) * sizeof(digit));
        const digit* paend = a.d + a.n;
        for (size_t i = 0; i < a.n; ++i) {
            twodigits f = a.d[i];
            digit* pz = z + (i << 1);
            const digit* pa = a.d + i + 1;
            twodigits carry = *pz + f * f;
            *pz++ = (digit)(carry & MASK);
            carry >>= SHIFT;
            f <<= 1;
            while (pa < paend) {
                carry += *pz + *pa++ * f;
                *pz++ = (digit)(carry & MASK);
                carry >>= SHIFT;
            }
            if (carry) {
                carry += *pz;
                *pz = (digit)(carry & MASK);
                carry >>= SHIFT;
                if (carry)
                    pz[1] = (digit)carry;
            }
        }
        return;
    }
    // the first row is written, each later one added to it, its last carry a digit no earlier
    // row reached: nothing to zero first
    if (a.n == 0)
        memset(z, 0, b.n * sizeof(digit));
    for (size_t i = 0; i < a.n; ++i) {
        twodigits carry = 0;
        const twodigits f = a.d[i];
        digit* pz = z + i;
        if (i == 0) {
            for (size_t j = 0; j < b.n; ++j) {
                carry += b.d[j] * f;
                *pz++ = (digit)(carry & MASK);
                carry >>= SHIFT;
            }
        } else {
            for (size_t j = 0; j < b.n; ++j) {
                carry += *pz + b.d[j] * f;
                *pz++ = (digit)(carry & MASK);
                carry >>= SHIFT;
            }
        }
        *pz = (digit)carry;
    }
}

// Whether the schoolbook algorithm multiplies the two (a no longer than b)
static bool is_school(span a, span b)
{
    return a.n <= (size_t)(same_digits(a, b) ? KARATSUBA_SQUARE_CUTOFF : KARATSUBA_CUTOFF);
}

// The scratch digits mul_digits takes for |a| * |b|: none for a schoolbook product. With l the
// longer operand of a balanced product, a level takes 4 * (l / 2 + 2) for its two sums and their
// product and passes the rest down, 4 * l and 12 a level in all; a lopsided one, of a shorter
// operand s, 2 * s for a slice's product, then what a product of s digits takes.
static size_t mul_scratch(size_t an, size_t bn, bool same)
{
    const size_t s = min_size(an, bn), l = max_size(an, bn);
    if (s <= (size_t)(same ? KARATSUBA_SQUARE_CUTOFF : KARATSUBA_CUTOFF))
        return 0;
    if (s > MAX_DIGITS / 8 - 512)
        snk_rt_out_of_memory();
    return (2 * s <= l ? 6 * s : 4 * l) + 512;
}

// |a| * |b| into z (a.n + b.n digits, none of them an operand's, every one written), with the
// scratch digits w (mul_scratch of them).
static void mul_digits(digit* restrict z, span a, span b, digit* restrict w)
{
    if (a.n > b.n) {
        const span t = a;
        a = b;
        b = t;
    }
    if (is_school(a, b)) {
        x_mul(z, a, b);
        return;
    }
    const size_t total = a.n + b.n;
    // halves of round numbers have zeros on top
    const bool same = same_digits(a, b);
    a.n = trim(a.d, a.n);
    b.n = same ? a.n : trim(b.d, b.n);
    if (a.n + b.n != total) {
        memset(z + a.n + b.n, 0, (total - a.n - b.n) * sizeof(digit));
        mul_digits(z, a, b, w);
        return;
    }
    if (2 * a.n <= b.n) {
        // k_lopsided_mul: b at least twice as long as a: b in slices as long as a
        memset(z, 0, total * sizeof(digit));
        for (size_t done = 0; done < b.n;) {
            const span slice = {b.d + done, min_size(b.n - done, a.n)};
            mul_digits(w, a, slice, w + a.n + slice.n);
            v_iadd(z + done, total - done, w, a.n + slice.n);
            done += slice.n;
        }
        return;
    }
    // k_mul: Karatsuba (Knuth 4.3.3). a = ah * BASE**sh + al, b the same; the products of the
    // high halves and of the low ones side by side in z, then
    // (ah + al) * (bh + bl) - ah * bh - al * bl added at sh.
    const size_t sh = b.n >> 1;
    const span al = {a.d, sh}, ah = {a.d + sh, a.n - sh};
    const span bl = {b.d, sh}, bh = {b.d + sh, b.n - sh};
    mul_digits(z, al, bl, w);
    mul_digits(z + 2 * sh, ah, bh, w);
    const size_t half = bh.n + 1;   // the longest half (sh is bh.n or one less), and a carry
    span s1 = {w, x_add(w, ah, al)}, s2 = s1;
    if (!same)
        s2 = (span){w + half, x_add(w + half, bh, bl)};
    digit* t = w + 2 * half;
    mul_digits(t, s1, s2, t + 2 * half);
    const size_t nt = s1.n + s2.n;
    v_isub(t, nt, z, trim(z, 2 * sh));   // (each at most the product in t)
    v_isub(t, nt, z + 2 * sh, trim(z + 2 * sh, total - 2 * sh));
    v_iadd(z + sh, total - sh, t, trim(t, nt));
}

// |a| * |b| into out, which is neither
static void mag_mul(mag* out, span a, span b, mag* work)
{
    mag_room(work, mul_scratch(a.n, b.n, same_digits(a, b)));
    mul_digits(mag_room(out, a.n + b.n), a, b, work->d);
    out->n = trim(out->d, a.n + b.n);
}

// -- divisions ---------------------------------------------------------------------------

// inplace_divrem1: z = a / n (z may be a), the remainder; 0 < n < BASE
static digit divrem1(digit* z, const digit* a, size_t size, digit n)
{
    twodigits rem = 0;
    for (size_t i = size; i-- > 0;) {
        const twodigits dividend = rem << SHIFT | a[i];
        const digit q = (digit)(dividend / n);
        rem = dividend - (twodigits)q * n;
        z[i] = q;
    }
    return (digit)rem;
}
static digit rem1(const digit* a, size_t size, digit n)
{
    twodigits rem = 0;
    for (size_t i = size; i-- > 0;)
        rem = (rem << SHIFT | a[i]) % n;
    return (digit)rem;
}

// Knuth's algorithm D (x_divrem's loop), in place: v (k + nw digits) by w (nw digits, two or
// more, the top one's top bit set), the top nw digits of v below w. The quotient's k digits go to
// a, which may be null; the remainder is left in v's low nw digits (those above hold nothing).
SNK_FORCE_INLINE void divide_knuth(digit* restrict a, digit* restrict v, size_t k, const digit* restrict w, size_t nw)
{
    const digit wm1 = w[nw - 1];
    const digit wm2 = w[nw - 2];
    for (size_t j = k; j-- > 0;) {
        digit* vk = v + j;
        // the quotient digit's estimate, which may be one too large (rarely)
        const digit vtop = vk[nw];
        const twodigits vv = ((twodigits)vtop << SHIFT) | vk[nw - 1];
        digit q = (digit)(vv / wm1);
        digit r = (digit)(vv % wm1);
        while ((twodigits)wm2 * q > (((twodigits)r << SHIFT) | vk[nw - 2])) {
            --q;
            r += wm1;
            if (r >= BASE)
                break;
        }
        // vk[0:nw+1] -= q * w[0:nw]
        int32_t zhi = 0;
        for (size_t i = 0; i < nw; ++i) {
            const stwodigits z = (int32_t)vk[i] + zhi - (stwodigits)q * (stwodigits)w[i];
            vk[i] = (digit)z & MASK;
            zhi = (int32_t)(z >> SHIFT);   // arithmetic
        }
        // add w back if q was too large
        if ((int32_t)vtop + zhi < 0) {
            digit c = 0;
            for (size_t i = 0; i < nw; ++i) {
                c += vk[i] + w[i];
                vk[i] = c & MASK;
                c >>= SHIFT;
            }
            --q;
        }
        if (a != NULL)
            a[j] = q;
    }
}

// The recursive division (CPython 3.14's Lib/_pylong.py, _div2n1n and _div3n2n; Burnikel and
// Ziegler's), over whole digits and in place, below which divide_knuth divides: _DIV_LIMIT's
// 4000 bits.
#define DIVIDE_LIMIT 134

static void divide_3n2n(digit* q, digit* a, const digit* b, size_t h, digit* w);

// a (2 * n digits) by b (n digits, the top bit set), the top n digits of a below b: the
// quotient's n digits into q, the remainder left in a's low n digits. w: scratch, n digits and
// mul_scratch of two halves.
static void divide_2n1n(digit* q, digit* a, const digit* b, size_t n, digit* w)
{
    const size_t used = trim(a, 2 * n);
    if (used < n || (used == n && cmp_digits(a, b, n) < 0)) {
        memset(q, 0, n * sizeof(digit));
        return;
    }
    if ((n & 1) != 0 || used - n < DIVIDE_LIMIT) {
        // (a digit more than the difference: the top n digits of what is divided are below b)
        const size_t k = min_size(used - n + 1, n);
        divide_knuth(q, a, k, b, n);
        memset(q + k, 0, (n - k) * sizeof(digit));
        return;
    }
    const size_t h = n / 2;
    divide_3n2n(q + h, a + h, b, h, w);
    divide_3n2n(q, a, b, h, w);
}

// a (3 * h digits) by b (2 * h digits), the top 2 * h digits of a below b: the quotient's h
// digits into q, the remainder left in a's low 2 * h digits.
static void divide_3n2n(digit* q, digit* a, const digit* b, size_t h, digit* w)
{
    // the top two thirds by b's high half
    int32_t top = 0;   // the remainder's digit above 2 * h, which may be negative below
    if (cmp_digits(a + 2 * h, b + h, h) < 0) {
        divide_2n1n(q, a + h, b + h, h, w);
    } else {   // equal: BASE**h - 1, and a + h's low third + b's high half
        for (size_t i = 0; i < h; ++i)
            q[i] = MASK;
        top = (int32_t)v_iadd(a + h, h, b + h, h);
    }
    // less the quotient times b's low half, made not negative by taking b back (twice at most)
    mul_digits(w, (span){q, h}, (span){b, h}, w + 2 * h);
    top -= (int32_t)v_isub(a, 2 * h, w, 2 * h);
    while (top < 0) {
        const digit one = 1;
        v_isub(q, h, &one, 1);
        top += (int32_t)v_iadd(a, 2 * h, b, 2 * h);
    }
}

// |a| by |b|, |a| >= |b|, b of more than DIVIDE_LIMIT digits (_divmod_pos): the quotient into q
// (a.n - b.n + 1 digits; may be null), the remainder into r (b.n digits), zeros on top left.
static void divide_recursive(digit* q, digit* r, span a, span b)
{
    // b shifted to n digits, a power of two times at most DIVIDE_LIMIT, its top bit set; a by as
    // much, in blocks of n digits
    size_t m = b.n, twos = 0;
    while (m > DIVIDE_LIMIT) {
        m = (m + 1) >> 1;
        ++twos;
    }
    const size_t n = m << twos;
    const size_t pad = n - b.n;
    const int d = SHIFT - bit_length_digit(b.d[b.n - 1]);
    const size_t used = a.n + pad + 1;
    const size_t blocks = (used + n - 1) / n;
    const size_t half = n / 2;
    const size_t nw = n + mul_scratch(half, half, false);
    if (used > MAX_DIGITS / 4 || n > MAX_DIGITS / 16)
        snk_rt_out_of_memory();
    digit* block = scratch_new(NULL, 0, n + (blocks + 1) * n + n + nw);
    digit *bs = block, *as = bs + n, *qs = as + (blocks + 1) * n, *w = qs + n;
    memset(bs, 0, pad * sizeof(digit));
    v_lshift(bs + pad, b.d, b.n, d);
    memset(as, 0, (blocks + 1) * n * sizeof(digit));
    as[a.n + pad] = v_lshift(as + pad, a.d, a.n, d);
    const size_t nq = a.n - b.n + 1;
    for (size_t i = blocks; i-- > 0;) {
        divide_2n1n(qs, as + i * n, bs, n, w);   // (the digits of a above are a remainder, below b)
        if (q != NULL && i * n < nq)
            memcpy(q + i * n, qs, min_size(n, nq - i * n) * sizeof(digit));
    }
    v_rshift(r, as + pad, b.n, d);
    free(block);
}

// The scratch digits divrem_digits takes for a schoolbook division
static size_t divide_scratch(size_t an, size_t bn) { return an + 1 + bn; }

// |a| = q * |b| + r, b not zero: the quotient into q (max(a.n - b.n + 1, 0) digits), null where
// it is not wanted, and the remainder into r (b.n digits), their counts in *nq (zeros on top
// left) and *nr. w: divide_scratch digits.
SNK_FORCE_INLINE void divrem_digits(digit* q, size_t* nq, digit* r, size_t* nr, span a, span b, digit* w)
{
    if (cmp_mag(a, b) < 0) {
        if (a.n != 0)
            memcpy(r, a.d, a.n * sizeof(digit));
        *nr = a.n;
        *nq = 0;
        return;
    }
    *nq = a.n - b.n + 1;
    if (b.n == 1) {
        r[0] = q != NULL ? divrem1(q, a.d, a.n, b.d[0]) : rem1(a.d, a.n, b.d[0]);
    } else if (b.n > 300 && a.n > b.n + 150) {   // CPython's threshold (longobject.c, long_divrem)
        divide_recursive(q, r, a, b);
    } else {
        // x_divrem: w's top digit gets its top bit set, v is shifted by as much
        digit *vs = w, *bs = w + a.n + 1;
        const int d = SHIFT - bit_length_digit(b.d[b.n - 1]);
        v_lshift(bs, b.d, b.n, d);
        size_t k = a.n - b.n;
        const digit carry = v_lshift(vs, a.d, a.n, d);
        if (carry != 0 || vs[a.n - 1] >= bs[b.n - 1]) {
            vs[a.n] = carry;
            ++k;
        } else {
            *nq = k;
        }
        divide_knuth(q, vs, k, bs, b.n);
        v_rshift(r, vs, b.n, d);
    }
    *nr = trim(r, b.n);
}

// The same rounded toward minus infinity (l_divmod), of signed operands: q a digit longer than
// divrem_digits', its sign sa * sb; the remainder's sign, which is sb or 0.
SNK_FORCE_INLINE int fdivmod_digits(digit* q, size_t* nq, digit* r, size_t* nr, int sa, span a, int sb, span b, digit* w)
{
    divrem_digits(q, nq, r, nr, a, b, w);
    if (*nr == 0)
        return 0;
    if (sa == sb)
        return sa;
    // rounded toward zero, floor is one below: |q| + 1, and |b| - |r| with b's sign
    *nr = x_sub(r, b, (span){r, *nr});
    if (q != NULL) {
        q[*nq] = 0;
        for (size_t i = 0; (q[i] = (q[i] + 1) & MASK) == 0; ++i) {
        }
    }
    ++*nq;
    return sb;
}

// |a| % |b| into out, which is neither
static void mag_rem(mag* out, span a, span b, mag* work)
{
    size_t nq = 0;
    mag_room(work, divide_scratch(a.n, b.n));
    divrem_digits(NULL, &nq, mag_room(out, min_size(a.n, b.n)), &out->n, a, b, work->d);
}

// -- gcd: Lehmer's algorithm (CPython 3.14's longobject.c, _PyLong_GCD) ----------------------

// a and b, of `room` digits each, and c and d, scratch of as many: the gcd (below 2**60 or
// *a's digits) in *a
static void gcd_mag(mag* a, mag* b, mag* c, mag* d, mag* work)
{
    if (cmp_mag(mag_span(a), mag_span(b)) < 0)
        mag_swap(a, b);
    size_t size_a;
    while ((size_a = a->n) > 2) {
        const digit *ad = a->d, *bd = b->d;
        const int nbits = bit_length_digit(ad[size_a - 1]);
        const size_t size_b = b->n;
        if (size_b == 0)
            return;
        // the top 2 * SHIFT bits of a into x, and the bits of b at the same places into y
        stwodigits x = (stwodigits)(((twodigits)ad[size_a - 1] << (2 * SHIFT - nbits))
                                    | ((twodigits)ad[size_a - 2] << (SHIFT - nbits)) | (ad[size_a - 3] >> nbits));
        stwodigits y = (stwodigits)((size_b >= size_a - 2 ? bd[size_a - 3] >> nbits : 0)
                                    | (size_b >= size_a - 1 ? (twodigits)bd[size_a - 2] << (SHIFT - nbits) : 0)
                                    | (size_b >= size_a ? (twodigits)bd[size_a - 1] << (2 * SHIFT - nbits) : 0));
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
            mag_rem(c, mag_span(a), mag_span(b), work);
            mag_swap(a, b);
            mag_swap(b, c);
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
        digit *cd = mag_room(c, size_a), *dd = mag_room(d, size_a);
        stwodigits c_carry = 0, d_carry = 0;
        size_t i = 0;
        for (; i < size_b; ++i) {
            c_carry += A * (stwodigits)ad[i] - B * (stwodigits)bd[i];
            d_carry += D * (stwodigits)bd[i] - C * (stwodigits)ad[i];
            cd[i] = (digit)(c_carry & MASK);
            dd[i] = (digit)(d_carry & MASK);
            c_carry >>= SHIFT;
            d_carry >>= SHIFT;
        }
        for (; i < size_a; ++i) {
            c_carry += A * (stwodigits)ad[i];
            d_carry -= C * (stwodigits)ad[i];
            cd[i] = (digit)(c_carry & MASK);
            dd[i] = (digit)(d_carry & MASK);
            c_carry >>= SHIFT;
            d_carry >>= SHIFT;
        }
        c->n = trim(cd, size_a);
        d->n = trim(dd, size_a);
        mag_swap(a, c);
        mag_swap(b, d);
    }
    // a fits 60 bits, so b does: Euclid on machine words
    twodigits x = 0, y = 0;
    for (size_t i = a->n; i-- > 0;)
        x = (x << SHIFT) | a->d[i];
    for (size_t i = b->n; i-- > 0;)
        y = (y << SHIFT) | b->d[i];
    while (y != 0) {
        const twodigits t = y;
        y = x % y;
        x = t;
    }
    const digit z[2] = {(digit)(x & MASK), (digit)(x >> SHIFT)};
    mag_set(a, (span){z, trim(z, 2)});
}

// -- making words ------------------------------------------------------------------------

static word from_magnitude(int sign, uint64_t u)
{
    const digit d[3] = {(digit)(u & MASK), (digit)((u >> SHIFT) & MASK), (digit)(u >> (2 * SHIFT))};
    return make(sign, d, 3);
}

snk_word snk_int_from_i64(int64_t v)
{
    if (fits_small(v))
        return from_small(v);
    return v < 0 ? from_magnitude(-1, 0 - (uint64_t)v) : from_magnitude(1, (uint64_t)v);
}

snk_word snk_int_from_u64(uint64_t v)
{
    return v <= (uint64_t)SMALL_MAX ? from_small((int64_t)v) : from_magnitude(1, v);
}

snk_word snk_int_from_i128(int64_t hi, uint64_t lo)
{
    const bool negative = hi < 0;
    uint64_t h = (uint64_t)hi, l = lo;
    if (negative) {   // the magnitude: the two's complement negated
        l = ~l + 1;
        h = ~h + (l == 0 ? 1 : 0);
    }
    digit d[5];
    for (int i = 0; i < 5; ++i) {
        d[i] = (digit)(l & MASK);
        l = (l >> SHIFT) | (h << (64 - SHIFT));
        h >>= SHIFT;
    }
    return make(negative ? -1 : 1, d, 5);
}

static digit digit_of(char c)
{
    return c <= '9' ? (digit)(c - '0') : c >= 'a' ? (digit)(c - 'a' + 10) : (digit)(c - 'A' + 10);
}

snk_status snk_int_from_digits(const char* text, size_t size, int base, bool negative, snk_word* out)
{
    *out = ZERO;
    const bool binary = (base & (base - 1)) == 0;
    int char_bits = 0;       // of a binary base, a character's bits
    twodigits convmax = 1;   // of another, base**convwidth, as many characters as keep it below BASE
    size_t convwidth = 0;
    size_t room;
    if (binary) {
        char_bits = bit_length_digit((digit)base) - 1;
        if (size > (SIZE_MAX - SHIFT) / 8)
            snk_rt_out_of_memory();
        room = (size * (size_t)char_bits + SHIFT - 1) / SHIFT;
    } else {
        if (size > SNK_INT_MAX_STR_DIGITS)
            return SNK_ERR_TOO_MANY_DIGITS;
        while (convmax * (twodigits)base < BASE) {
            convmax *= (twodigits)base;
            ++convwidth;
        }
        room = size / convwidth + 1;
    }
    digit small[STACK_DIGITS];
    snk_big* cell = room > STACK_DIGITS ? new_cell(room) : NULL;
    digit* z = cell != NULL ? snk_big_digits(cell) : small;
    size_t n = 0;
    if (binary) {
        // long_from_binary_base: the bits of each character, from the least significant
        twodigits accum = 0;
        int accumbits = 0;
        for (size_t i = size; i-- > 0;) {
            accum |= (twodigits)digit_of(text[i]) << accumbits;
            accumbits += char_bits;
            if (accumbits >= SHIFT) {
                z[n++] = (digit)(accum & MASK);
                accum >>= SHIFT;
                accumbits -= SHIFT;
            }
        }
        if (accumbits)
            z[n++] = (digit)accum;
    } else {
        // long_from_non_binary_base: z = z * base**convwidth + the next characters' value
        for (size_t i = 0; i < size;) {
            twodigits c = 0, mult = 1;
            for (size_t k = 0; k < convwidth && i < size; ++k, ++i) {
                c = c * (twodigits)base + digit_of(text[i]);
                mult *= (twodigits)base;
            }
            for (size_t j = 0; j < n; ++j) {
                c += (twodigits)z[j] * mult;
                z[j] = (digit)(c & MASK);
                c >>= SHIFT;
            }
            if (c != 0)   // (below mult, so below BASE)
                z[n++] = (digit)c;
        }
    }
    const int sign = negative ? -1 : 1;
    *out = cell != NULL ? settle_cell(cell, sign, n) : make(sign, z, n);
    return SNK_OK;
}

// PyLong_FromDouble's digits: the magnitude of trunc(x), x finite, into z: their count
#define DOUBLE_DIGITS (DBL_MAX_EXP / SHIFT + 1)
static size_t digits_of_double(digit* z, double x)
{
    x = fabs(trunc(x));
    if (x < 1.0)
        return 0;
    int expo = 0;
    double frac = frexp(x, &expo);   // x = frac * 2**expo, 0.5 <= frac < 1
    const size_t n = (size_t)((expo - 1) / SHIFT + 1);
    frac = ldexp(frac, (expo - 1) % SHIFT + 1);
    for (size_t i = n; i-- > 0;) {
        const digit bits = (digit)frac;
        z[i] = bits;
        frac = frac - (double)bits;
        frac = ldexp(frac, SHIFT);
    }
    return trim(z, n);
}

snk_status snk_int_from_double(double x, snk_word* out)
{
    *out = ZERO;
    if (isinf(x))
        return SNK_ERR_INFINITY;
    if (isnan(x))
        return SNK_ERR_NAN;
    if (x > -4611686018427387904.0 && x < 4611686018427387904.0) {   // |x| < 2**62
        *out = from_small((int64_t)x);
        return SNK_OK;
    }
    digit z[DOUBLE_DIGITS];
    const size_t n = digits_of_double(z, x);
    *out = make(x < 0 ? -1 : 1, z, n);
    return SNK_OK;
}

// -- reading words -----------------------------------------------------------------------

static uint64_t low_u64(span m)
{
    uint64_t u = 0;
    for (size_t i = min_size(m.n, 3); i-- > 0;)
        u = (u << SHIFT) | m.d[i];
    return u;
}

bool snk_int_to_i64(snk_word w, int64_t* out)
{
    if (!is_big(w)) {
        *out = value_of(w);
        return true;
    }
    view v;
    view_word(&v, w);
    if (bit_length_mag(v.m) > 64)
        return false;
    const uint64_t u = low_u64(v.m);
    if (v.sign > 0 ? u > (uint64_t)INT64_MAX : u > ((uint64_t)1 << 63))
        return false;
    *out = (int64_t)(v.sign < 0 ? 0 - u : u);
    return true;
}

bool snk_int_to_u64(snk_word w, uint64_t* out)
{
    view v;
    view_word(&v, w);
    if (v.sign < 0 || bit_length_mag(v.m) > 64)
        return false;
    *out = low_u64(v.m);
    return true;
}

uint64_t snk_int_low_bits(snk_word w)
{
    view v;
    view_word(&v, w);
    const uint64_t u = low_u64(v.m);
    return v.sign < 0 ? 0 - u : u;
}

int snk_int_sign(snk_word w)
{
    if (is_big(w))
        return big_of(w)->size < 0 ? -1 : 1;
    const int64_t x = value_of(w);
    return (x > 0) - (x < 0);
}

int64_t snk_int_bit_length(snk_word w)
{
    view v;
    view_word(&v, w);
    return bit_length_mag(v.m);
}

// -- arithmetic --------------------------------------------------------------------------

// sa * |a| + sb * |b|, written in the result's cell
static word sum_in_cell(int sa, span a, int sb, span b)
{
    snk_big* r = new_cell(max_size(a.n, b.n) + 1);
    size_t n = 0;
    const int sign = add_signed(snk_big_digits(r), &n, sa, a, sb, b);
    return settle_cell(r, sign, n);
}

// a + sign_b * b, one of them not small
SNK_FORCE_INLINE word add_words(word a, word b, int sign_b)
{
    view x, y;
    view_word(&x, a);
    view_word(&y, b);
    y.sign *= sign_b;
    if (x.m.n < STACK_DIGITS && y.m.n < STACK_DIGITS) {
        digit z[STACK_DIGITS + 1];
        size_t n = 0;
        const int sign = add_signed(z, &n, x.sign, x.m, y.sign, y.m);
        return make(sign, z, n);
    }
    return sum_in_cell(x.sign, x.m, y.sign, y.m);
}

snk_word snk_int_add(snk_word a, snk_word b)
{
    if (both_small(a, b))   // |a + b| < 2**63: no overflow
        return snk_int_from_i64(small_value(a) + small_value(b));
    return add_words(a, b, 1);
}

snk_word snk_int_sub(snk_word a, snk_word b)
{
    if (both_small(a, b))
        return snk_int_from_i64(small_value(a) - small_value(b));
    return add_words(a, b, -1);
}

// add_words in a's cell, a big
SNK_FORCE_INLINE word add_words_into(word a, word b, int sign_b)
{
    view x, y;
    view_word(&x, a);
    view_word(&y, b);
    y.sign *= sign_b;
    if (x.m.n < STACK_DIGITS && y.m.n < STACK_DIGITS) {
        digit z[STACK_DIGITS + 1];
        size_t n = 0;
        const int sign = add_signed(z, &n, x.sign, x.m, y.sign, y.m);
        return make_into(a, sign, z, n);
    }
    snk_big* r = big_of(a);
    if (r->capacity <= max_size(x.m.n, y.m.n) || !snk_rt_big_owned(r))
        return sum_in_cell(x.sign, x.m, y.sign, y.m);
    size_t n = 0;
    const int sign = add_signed(snk_big_digits(r), &n, x.sign, x.m, y.sign, y.m);
    if (n <= 3)
        return make(sign, snk_big_digits(r), n);
    set_size(r, sign, n);
    return a;
}

snk_word snk_int_add_into(snk_word a, snk_word b) { return is_big(a) ? add_words_into(a, b, 1) : snk_int_add(a, b); }
snk_word snk_int_sub_into(snk_word a, snk_word b) { return is_big(a) ? add_words_into(a, b, -1) : snk_int_sub(a, b); }

// The product of two magnitudes, not zero, written in its cell
static word product_in_cell(int sign, span a, span b)
{
    snk_big* r = new_cell(a.n + b.n);
    digit* w = NULL;
    const size_t nw = mul_scratch(a.n, b.n, same_digits(a, b));
    if (nw != 0)
        w = scratch_new(NULL, 0, nw);
    mul_digits(snk_big_digits(r), a, b, w);
    free(w);
    return settle_cell(r, sign, a.n + b.n);
}

// into: a's cell may take the result
SNK_FORCE_INLINE word mul_words(word a, word b, bool into)
{
    view x, y;
    view_word(&x, a);
    view_word(&y, b);
    const int sign = x.sign * y.sign;
    if (sign == 0)
        return ZERO;
    if (x.m.n < STACK_DIGITS && y.m.n < STACK_DIGITS) {
        digit z[2 * STACK_DIGITS];
        if (x.m.n > y.m.n)
            x_mul(z, y.m, x.m);
        else
            x_mul(z, x.m, y.m);
        return into ? make_into(a, sign, z, x.m.n + y.m.n) : make(sign, z, x.m.n + y.m.n);
    }
    return product_in_cell(sign, x.m, y.m);
}

snk_word snk_int_mul(snk_word a, snk_word b) { return mul_words(a, b, false); }
snk_word snk_int_mul_into(snk_word a, snk_word b) { return mul_words(a, b, true); }

snk_word snk_int_copy(snk_word a)
{
    view x;
    view_word(&x, a);
    return make_span(x.sign, x.m);
}

snk_word snk_int_neg(snk_word a)
{
    if (is_small(a) && a != from_small(SMALL_MIN))
        return from_small(-small_value(a));
    view x;
    view_word(&x, a);
    return make_span(-x.sign, x.m);
}

snk_word snk_int_abs(snk_word a)
{
    view x;
    view_word(&x, a);
    return make_span(1, x.m);
}

snk_word snk_int_invert(snk_word a)
{
    // ~a is -a - 1
    if (is_small(a))
        return from_small(~small_value(a));
    return snk_int_sub(snk_int_neg(a), from_small(1));
}

snk_word snk_int_gcd(snk_word a, snk_word b)
{
    view x, y;
    view_word(&x, a);
    view_word(&y, b);
    mag ma = {0}, mb = {0}, mc = {0}, md = {0}, work = {0};
    mag_set(&ma, x.m);
    mag_set(&mb, y.m);
    gcd_mag(&ma, &mb, &mc, &md, &work);
    const word g = make_span(1, mag_span(&ma));
    mag_free(&ma);
    mag_free(&mb);
    mag_free(&mc);
    mag_free(&md);
    mag_free(&work);
    return g;
}

snk_status snk_int_divmod(snk_word a, snk_word b, snk_word* quo, snk_word* rem)
{
    if (both_small(a, b) && b != 0) {
        // both at most 2**62 in magnitude: the division cannot overflow
        const int64_t p = small_value(a), q = small_value(b);
        int64_t d = p / q, m = p % q;
        if (m != 0 && ((m < 0) != (q < 0))) {
            d -= 1;
            m += q;
        }
        if (rem != NULL)
            *rem = from_small(m);
        if (quo != NULL)
            *quo = snk_int_from_i64(d);   // SMALL_MIN // -1 leaves the small range
        return SNK_OK;
    }
    view x, y;
    view_word(&x, a);
    view_word(&y, b);
    if (y.sign == 0) {
        if (rem != NULL)
            *rem = ZERO;
        if (quo != NULL)
            *quo = ZERO;
        return SNK_ERR_ZERO_DIVISION;
    }
    size_t nq = 0, nr = 0;
    if (x.m.n < STACK_DIGITS && y.m.n < STACK_DIGITS) {
        digit q[STACK_DIGITS + 1], r[STACK_DIGITS], w[2 * STACK_DIGITS];
        const int sr = fdivmod_digits(quo != NULL ? q : NULL, &nq, r, &nr, x.sign, x.m, y.sign, y.m, w);
        if (rem != NULL)
            *rem = make(sr, r, nr);
        if (quo != NULL)
            *quo = make(x.sign * y.sign, q, nq);
        return SNK_OK;
    }
    if (x.sign * y.sign >= 0 && cmp_mag(x.m, y.m) < 0) {   // 0 and a itself
        if (rem != NULL)
            *rem = make_span(x.sign, x.m);
        if (quo != NULL)
            *quo = ZERO;
        return SNK_OK;
    }
    // the quotient written in its cell, the remainder in scratch
    snk_big* cell = quo != NULL ? new_cell((x.m.n < y.m.n ? 0 : x.m.n - y.m.n + 1) + 1) : NULL;
    digit small[4 * STACK_DIGITS];
    digit* r = scratch_new(small, 4 * STACK_DIGITS, y.m.n + divide_scratch(x.m.n, y.m.n));
    const int sr = fdivmod_digits(cell != NULL ? snk_big_digits(cell) : NULL, &nq, r, &nr, x.sign, x.m, y.sign, y.m, r + y.m.n);
    if (rem != NULL)
        *rem = make(sr, r, nr);
    scratch_free(small, r);
    if (quo != NULL)
        *quo = settle_cell(cell, x.sign * y.sign, nq);
    return SNK_OK;
}

// |a| << n into z (a.n + n / SHIFT + 1 digits): their count
SNK_FORCE_INLINE size_t shl_digits(digit* z, span a, uint64_t n)
{
    const size_t digits = (size_t)(n / SHIFT);
    memset(z, 0, digits * sizeof(digit));
    z[a.n + digits] = v_lshift(z + digits, a.d, a.n, (int)(n % SHIFT));
    return trim(z, a.n + digits + 1);
}

// |a| >> n toward zero into z (a.n - n / SHIFT digits, one at least): their count; *lost: a bit
// shifted out was set
static size_t shr_digits(digit* z, span a, uint64_t n, bool* lost)
{
    *lost = false;
    if (n / SHIFT >= a.n) {
        *lost = a.n > 0;
        return 0;
    }
    const size_t digits = (size_t)(n / SHIFT);
    for (size_t i = 0; i < digits && !*lost; ++i)
        *lost = a.d[i] != 0;
    if (v_rshift(z, a.d + digits, a.n - digits, (int)(n % SHIFT)) != 0)
        *lost = true;
    return trim(z, a.n - digits);
}

// A shift's count into *count: SNK_ERR_SHIFT_TOO_LARGE past 64 bits
SNK_FORCE_INLINE snk_status shift_count(word n, int64_t* count)
{
    if (is_big(n) && !snk_int_to_i64(n, count))
        return snk_int_sign(n) < 0 ? SNK_ERR_NEGATIVE_SHIFT : SNK_ERR_SHIFT_TOO_LARGE;
    if (!is_big(n))
        *count = value_of(n);
    return *count < 0 ? SNK_ERR_NEGATIVE_SHIFT : SNK_OK;
}

snk_status snk_int_lshift(snk_word a, snk_word n, snk_word* out)
{
    *out = ZERO;
    int64_t count = 0;
    const snk_status status = shift_count(n, &count);
    if (status == SNK_ERR_NEGATIVE_SHIFT)
        return status;
    view x;
    view_word(&x, a);
    if (x.sign == 0)
        return SNK_OK;
    if (status != SNK_OK)
        return status;
    const uint64_t digits = (uint64_t)count / SHIFT;
    if (x.m.n + digits > 3) {   // big: shifted straight into its cell
        if (digits >= MAX_DIGITS - x.m.n - 1)
            snk_rt_out_of_memory();
        snk_big* r = new_cell(x.m.n + (size_t)digits + 1);
        set_size(r, x.sign, shl_digits(snk_big_digits(r), x.m, (uint64_t)count));
        *out = word_of(r);
        return SNK_OK;
    }
    digit z[4];
    const size_t used = shl_digits(z, x.m, (uint64_t)count);
    *out = make(x.sign, z, used);
    return SNK_OK;
}

snk_status snk_int_rshift(snk_word a, snk_word n, snk_word* out)
{
    *out = ZERO;
    int64_t count = 0;
    const snk_status status = shift_count(n, &count);
    if (status == SNK_ERR_NEGATIVE_SHIFT)
        return status;
    if (status != SNK_OK) {   // every bit shifted out
        *out = from_small(snk_int_sign(a) < 0 ? -1 : 0);
        return SNK_OK;
    }
    if (is_small(a)) {
        *out = from_small(small_value(a) >> (count < 63 ? count : 63));   // rounds toward minus infinity
        return SNK_OK;
    }
    view x;
    view_word(&x, a);
    const size_t room = (uint64_t)count / SHIFT >= x.m.n ? 1 : x.m.n - (size_t)(count / SHIFT) + 1;
    digit small[STACK_DIGITS];
    snk_big* cell = room > STACK_DIGITS ? new_cell(room) : NULL;
    digit* z = cell != NULL ? snk_big_digits(cell) : small;
    bool lost = false;
    size_t used = shr_digits(z, x.m, (uint64_t)count, &lost);
    if (x.sign < 0 && lost) {
        const digit one = 1;
        used = x_add(z, (span){z, used}, (span){&one, 1});
    }
    *out = cell != NULL ? settle_cell(cell, x.sign, used) : make(x.sign, z, used);
    return SNK_OK;
}

// -- & | ^ (long_bitwise): on infinite two's complements ------------------------------------

typedef enum bit_op { BIT_AND, BIT_OR, BIT_XOR } bit_op;

static uint64_t bits_of(bit_op op, uint64_t x, uint64_t y) { return op == BIT_AND ? x & y : op == BIT_OR ? x | y : x ^ y; }

// op of two magnitudes, into z (as many digits as the longer): their count
static size_t bitwise_digits(digit* restrict z, bit_op op, span a, span b)
{
    const span lo = a.n < b.n ? a : b, hi = a.n < b.n ? b : a;
    size_t i = 0;
    switch (op) {
    case BIT_AND:
        for (; i < lo.n; ++i)
            z[i] = hi.d[i] & lo.d[i];
        return lo.n;
    case BIT_OR:
        for (; i < lo.n; ++i)
            z[i] = hi.d[i] | lo.d[i];
        break;
    case BIT_XOR:
        for (; i < lo.n; ++i)
            z[i] = hi.d[i] ^ lo.d[i];
        break;
    }
    if (hi.n != lo.n)
        memcpy(z + lo.n, hi.d + lo.n, (hi.n - lo.n) * sizeof(digit));
    return hi.n;
}

// The same with a negative operand, digit by digit through the two's complements, into z (a digit
// more than the longer): their count, the result's sign in *sign
static size_t bitwise_signed(digit* z, bit_op op, const view* a, const view* b, int* sign)
{
    const size_t n = max_size(a->m.n, b->m.n) + 1;
    const digit fa = a->sign < 0 ? MASK : 0, fb = b->sign < 0 ? MASK : 0;
    const digit fz = (digit)bits_of(op, fa, fb);
    // -v is ~v + 1, for an operand and for the result
    digit ca = fa & 1, cb = fb & 1, cz = fz & 1;
    for (size_t i = 0; i < n; ++i) {
        const digit x = ((i < a->m.n ? a->m.d[i] : 0) ^ fa) + ca, y = ((i < b->m.n ? b->m.d[i] : 0) ^ fb) + cb;
        ca = x >> SHIFT;
        cb = y >> SHIFT;
        const digit r = (((digit)bits_of(op, x, y) & MASK) ^ fz) + cz;
        cz = r >> SHIFT;
        z[i] = r & MASK;
    }
    *sign = fz != 0 ? -1 : 1;
    return n;
}

static word bitwise(word a, word b, bit_op op)
{
    if (is_bool(a) && is_bool(b))
        return bits_of(op, a == TRUE_WORD, b == TRUE_WORD) != 0 ? TRUE_WORD : FALSE_WORD;
    if (both_small(a, b))
        return (word)bits_of(op, (uint64_t)a, (uint64_t)b);
    // a big one & a small one not negative: within the small one's bits, the big one's low
    // 64 bits in two's complement
    if (op == BIT_AND && (is_small(a) || is_small(b))) {
        const word s = is_small(a) ? a : b, other = is_small(a) ? b : a;
        if (s >= 0 && !is_bool(other))
            return from_small((int64_t)(snk_int_low_bits(other) & (uint64_t)small_value(s)));
    }
    view va, vb;
    view_word(&va, a);
    view_word(&vb, b);
    const bool positive = va.sign >= 0 && vb.sign >= 0;
    const size_t longer = max_size(va.m.n, vb.m.n);
    // | of two non-negative ints, one of more than 3 digits: its digits are the result's top, so
    // the result is big; written in a cell of its size
    if (op == BIT_OR && positive && longer > 3) {
        snk_big* r = new_cell(longer);
        set_size(r, 1, bitwise_digits(snk_big_digits(r), op, va.m, vb.m));
        return word_of(r);
    }
    const size_t room = positive ? (op == BIT_AND ? min_size(va.m.n, vb.m.n) : longer) : longer + 1;
    digit small[STACK_DIGITS + 1];
    snk_big* cell = room > STACK_DIGITS + 1 ? new_cell(room) : NULL;
    digit* z = cell != NULL ? snk_big_digits(cell) : small;
    int sign = 1;
    const size_t n = positive ? bitwise_digits(z, op, va.m, vb.m) : bitwise_signed(z, op, &va, &vb, &sign);
    return cell != NULL ? settle_cell(cell, sign, n) : make(sign, z, n);
}

snk_word snk_int_and(snk_word a, snk_word b) { return bitwise(a, b, BIT_AND); }
snk_word snk_int_or(snk_word a, snk_word b) { return bitwise(a, b, BIT_OR); }
snk_word snk_int_xor(snk_word a, snk_word b) { return bitwise(a, b, BIT_XOR); }

// a | b in a's cell: a non-negative, b non-negative and no longer (the result a's length);
// otherwise as snk_int_or
snk_word snk_int_or_into(snk_word a, snk_word b)
{
    if (is_big(a) && !is_bool(b)) {
        snk_big* r = big_of(a);
        view y;
        view_word(&y, b);
        if (r->size > 0 && y.sign >= 0 && y.m.n <= (size_t)r->size && snk_rt_big_owned(r)) {
            digit* z = snk_big_digits(r);
            for (size_t i = 0; i < y.m.n; ++i)
                z[i] |= y.m.d[i];
            return a;
        }
    }
    return snk_int_or(a, b);
}

// -- powers ------------------------------------------------------------------------------

snk_word snk_int_pow(snk_word a, snk_word n)
{
    view x, e;
    view_word(&x, a);
    view_word(&e, n);
    if (e.sign == 0)
        return from_small(1);
    const bool odd = (e.m.d[0] & 1) != 0;
    if (x.sign == 0 || (x.m.n == 1 && x.m.d[0] == 1))   // 0 ** n, 1 ** n, (-1) ** n: any exponent
        return from_small(x.sign < 0 && !odd ? 1 : x.sign);
    int64_t k = 0;
    if (!snk_int_to_i64(n, &k))
        snk_rt_out_of_memory();
    // the result has about bit_length(a) * k bits: past what a cell holds, the heap runs out
    if (k > (int64_t)MAX_DIGITS * SHIFT / bit_length_mag(x.m))
        snk_rt_out_of_memory();
    const digit one = 1;
    mag base = {0}, z = {0}, t = {0}, work = {0};
    mag_set(&base, x.m);
    mag_set(&z, (span){&one, 1});
    // right to left: z *= base for each set bit, base squared between
    for (uint64_t left = (uint64_t)k;;) {
        if (left & 1) {
            mag_mul(&t, mag_span(&z), mag_span(&base), &work);
            mag_swap(&z, &t);
        }
        left >>= 1;
        if (left == 0)
            break;
        mag_mul(&t, mag_span(&base), mag_span(&base), &work);
        mag_swap(&base, &t);
    }
    const word w = make_span(x.sign < 0 && odd ? -1 : 1, mag_span(&z));
    mag_free(&base);
    mag_free(&z);
    mag_free(&t);
    mag_free(&work);
    return w;
}

// long_invmod: the inverse of a modulo c (a and c positive or a negative: only |a| % c is read),
// by Euclid's algorithm, into out, below c; false where there is none. c > 1.
static bool inverse(mag* out, int sa, span a, span c, mag* work)
{
    // x = b * a, y = d * a modulo c, by magnitudes: the signs of b and d alternate
    mag x = {0}, y = {0}, b = {0}, d = {0}, q = {0}, r = {0}, t = {0};
    const digit one = 1;
    mag_rem(&x, a, c, work);
    if (sa < 0 && x.n != 0) {   // a % c, not negative
        mag_room(&t, c.n);
        t.n = x_sub(t.d, c, mag_span(&x));
        mag_swap(&x, &t);
    }
    mag_set(&y, c);
    mag_set(&b, (span){&one, 1});
    int sb = 1;   // b's sign; d's is the other
    while (y.n != 0) {
        size_t nq = 0;
        mag_room(work, divide_scratch(x.n, y.n));
        mag_room(&q, x.n + 1);
        mag_room(&r, y.n);
        divrem_digits(q.d, &nq, r.d, &r.n, mag_span(&x), mag_span(&y), work->d);
        q.n = trim(q.d, nq);
        mag_swap(&x, &y);
        mag_swap(&y, &r);
        // b, d = d, b - q * d: of opposite signs, so |b| + q * |d|
        if (q.n != 0 && d.n != 0)
            mag_mul(&t, mag_span(&q), mag_span(&d), work);
        else
            t.n = 0;
        mag_room(&r, max_size(t.n, b.n) + 1);
        r.n = x_add(r.d, mag_span(&t), mag_span(&b));
        mag_swap(&b, &d);
        mag_swap(&d, &r);
        sb = -sb;
    }
    const bool found = x.n == 1 && x.d[0] == 1;
    if (found) {
        mag_rem(out, mag_span(&b), c, work);
        if (sb < 0 && out->n != 0) {
            mag_room(&t, c.n);
            t.n = x_sub(t.d, c, mag_span(out));
            mag_swap(out, &t);
        }
    }
    mag_free(&x);
    mag_free(&y);
    mag_free(&b);
    mag_free(&d);
    mag_free(&q);
    mag_free(&r);
    mag_free(&t);
    return found;
}

snk_status snk_int_pow_mod(snk_word a, snk_word n, snk_word m, snk_word* out)
{
    *out = ZERO;
    view va, vn, vm;
    view_word(&va, a);
    view_word(&vn, n);
    view_word(&vm, m);
    if (vm.sign == 0)
        return SNK_ERR_ZERO_MODULUS;
    const span c = vm.m;
    if (c.n == 1 && c.d[0] == 1)
        return SNK_OK;
    mag base = {0}, z = {0}, t = {0}, work = {0};
    snk_status status = SNK_OK;
    if (vn.sign < 0) {
        if (!inverse(&base, va.sign, va.m, c, &work))
            status = SNK_ERR_NOT_INVERTIBLE;
    } else {   // a % |m|
        mag_rem(&base, va.m, c, &work);
        if (va.sign < 0 && base.n != 0) {
            mag_room(&t, c.n);
            t.n = x_sub(t.d, c, mag_span(&base));
            mag_swap(&base, &t);
        }
    }
    if (status == SNK_OK) {
        // left to right over the exponent's bits, reduced after each product
        const digit one = 1;
        mag_set(&z, (span){&one, 1});
        for (int64_t i = bit_length_mag(vn.m); i-- > 0;) {
            mag_mul(&t, mag_span(&z), mag_span(&z), &work);
            mag_rem(&z, mag_span(&t), c, &work);
            if ((vn.m.d[i / SHIFT] >> (i % SHIFT)) & 1) {
                mag_mul(&t, mag_span(&z), mag_span(&base), &work);
                mag_rem(&z, mag_span(&t), c, &work);
            }
        }
        int sign = 1;
        if (vm.sign < 0 && z.n != 0) {   // the modulus's sign: z - |m|
            mag_room(&t, c.n);
            t.n = x_sub(t.d, c, mag_span(&z));
            mag_swap(&z, &t);
            sign = -1;
        }
        *out = make_span(sign, mag_span(&z));
    }
    mag_free(&base);
    mag_free(&z);
    mag_free(&t);
    mag_free(&work);
    return status;
}

// -- comparison, hash, float -------------------------------------------------------------

int snk_int_compare(snk_word a, snk_word b)
{
    if (!is_big(a) && !is_big(b)) {
        const int64_t x = value_of(a), y = value_of(b);
        return x < y ? -1 : x > y ? 1 : 0;
    }
    view x, y;
    view_word(&x, a);
    view_word(&y, b);
    if (x.sign != y.sign)
        return x.sign < y.sign ? -1 : 1;
    const int c = cmp_mag(x.m, y.m);
    return x.sign < 0 ? -c : c;
}

int snk_int_compare_double(snk_word a, double x)
{
    if (isnan(x))
        return 2;
    if (isinf(x))
        return x > 0 ? -1 : 1;
    view v;
    view_word(&v, a);
    const int xs = x < 0 ? -1 : x > 0 ? 1 : 0;
    if (v.sign != xs)   // a zero x with a fraction (0.5) still has the sign of x
        return v.sign < xs ? -1 : 1;
    if (v.sign == 0)
        return 0;
    // the same sign: compare magnitudes, the integer part first, then the fraction
    digit z[DOUBLE_DIGITS];
    const span whole = {z, digits_of_double(z, x)};
    int c = cmp_mag(v.m, whole);
    if (c == 0 && trunc(x) != x)
        c = -1;   // |a| == |trunc(x)| < |x|
    return v.sign < 0 ? -c : c;
}

int64_t snk_int_hash(snk_word a)
{
    enum { HASH_BITS = 61 };
    const uint64_t modulus = ((uint64_t)1 << HASH_BITS) - 1;
    view v;
    view_word(&v, a);
    uint64_t x = 0;
    for (size_t i = v.m.n; i-- > 0;) {
        // x * 2**SHIFT modulo 2**61 - 1 is a rotation of x's 61 bits
        x = ((x << SHIFT) & modulus) | (x >> (HASH_BITS - SHIFT));
        x += v.m.d[i];
        if (x >= modulus)
            x -= modulus;
    }
    if (v.sign < 0)
        x = 0 - x;
    if (x == UINT64_MAX)
        x = UINT64_MAX - 1;
    return (int64_t)x;
}

// The magnitude's top 64 bits, the lowest set as well where a bit below them is, so that a double
// is rounded from them once, half to even; the bits below them in *shift (0 for 64 bits or less).
SNK_FORCE_INLINE uint64_t top_bits(span a, int64_t* shift)
{
    const int64_t below = bit_length_mag(a) - 64;
    if (below <= 0) {
        *shift = 0;
        return low_u64(a);
    }
    *shift = below;
    const size_t at = (size_t)(below / SHIFT);
    const int bit = (int)(below % SHIFT);
    // digit `at` from `bit` on, then the two or three above it: 90 - bit bits in three digits
    uint64_t u = (uint64_t)(a.d[at] >> bit) | (uint64_t)a.d[at + 1] << (SHIFT - bit) | (uint64_t)a.d[at + 2] << (2 * SHIFT - bit);
    if (bit > 3 * SHIFT - 64)
        u |= (uint64_t)a.d[at + 3] << (3 * SHIFT - bit);
    bool lost = (a.d[at] & (((digit)1 << bit) - 1)) != 0;
    for (size_t i = at; i-- > 0 && !lost;)
        lost = a.d[i] != 0;
    return u | (lost ? 1 : 0);
}

snk_status snk_int_to_double(snk_word a, double* out)
{
    if (!is_big(a)) {
        *out = (double)value_of(a);   // correctly rounded
        return SNK_OK;
    }
    view v;
    view_word(&v, a);
    int64_t shift = 0;
    const double top = (double)top_bits(v.m, &shift);   // at least 2**62
    const double x = shift > DBL_MAX_EXP ? HUGE_VAL : ldexp(top, (int)shift);
    if (isinf(x)) {
        *out = 0.0;
        return SNK_ERR_FLOAT_OVERFLOW;
    }
    *out = v.sign < 0 ? -x : x;
    return SNK_OK;
}

// Whether the magnitude is below 2**DBL_MANT_DIG, so a double exactly; and that double
#define MANT_DIG_DIGITS (DBL_MANT_DIG / SHIFT)
#define MANT_DIG_BITS (DBL_MANT_DIG % SHIFT)
static bool is_exact(span s)
{
    return s.n <= MANT_DIG_DIGITS || (s.n == MANT_DIG_DIGITS + 1 && s.d[MANT_DIG_DIGITS] >> MANT_DIG_BITS == 0);
}
static double exact_double(span s)
{
    double x = s.d[s.n - 1];
    for (size_t i = s.n - 1; i-- > 0;)
        x = x * BASE + s.d[i];
    return x;
}

// long_true_divide
snk_status snk_int_truediv(snk_word aw, snk_word bw, double* out)
{
    *out = 0.0;
    view va, vb;
    view_word(&va, aw);
    view_word(&vb, bw);
    const span a = va.m, b = vb.m;
    const bool negate = (va.sign < 0) != (vb.sign < 0);
    if (b.n == 0)
        return SNK_ERR_ZERO_DIVISION;
    if (negate)
        *out = -0.0;
    if (a.n == 0)
        return SNK_OK;
    if (is_exact(a) && is_exact(b)) {   // one correctly rounded division
        const double r = exact_double(a) / exact_double(b);
        *out = negate ? -r : r;
        return SNK_OK;
    }
    const int64_t diff = (int64_t)a.n * SHIFT + bit_length_digit(a.d[a.n - 1])
                       - ((int64_t)b.n * SHIFT + bit_length_digit(b.d[b.n - 1]));
    if (diff > DBL_MAX_EXP) {
        *out = 0.0;
        return SNK_ERR_FLOAT_OVERFLOW;
    }
    if (diff < DBL_MIN_EXP - DBL_MANT_DIG - 1)
        return SNK_OK;
    const int64_t shift = (diff > DBL_MIN_EXP ? diff : DBL_MIN_EXP) - DBL_MANT_DIG - 2;
    // x = |a| * 2**-shift, a digit or two longer than b at most (or a's own length)
    const size_t nx = shift <= 0 ? a.n + (size_t)(-shift / SHIFT) + 1
                                 : (uint64_t)(shift / SHIFT) >= a.n ? 1 : a.n - (size_t)(shift / SHIFT);
    digit small[2 * STACK_DIGITS];
    digit* xs = scratch_new(small, 2 * STACK_DIGITS, 2 * nx + 1 + b.n + divide_scratch(nx, b.n));
    digit *qs = xs + nx, *rs = qs + nx + 1, *w = rs + b.n;
    bool inexact = false;
    span x = {xs, 0};
    x.n = shift <= 0 ? shl_digits(xs, a, (uint64_t)-shift) : shr_digits(xs, a, (uint64_t)shift, &inexact);
    // x //= b, inexact if the remainder is not zero
    size_t nq = 0, nr = 0;
    divrem_digits(qs, &nq, rs, &nr, x, b, w);
    if (nr != 0)
        inexact = true;
    size_t x_size = trim(qs, nq);
    const int64_t x_bits = bit_length_mag((span){qs, x_size});
    const int64_t extra_bits = (x_bits > DBL_MIN_EXP - shift ? x_bits : DBL_MIN_EXP - shift) - DBL_MANT_DIG;
    // round the low digit in place, half to even
    const digit mask = (digit)1 << (extra_bits - 1);
    digit low = qs[0] | (digit)inexact;
    if ((low & mask) && (low & (3U * mask - 1U)))
        low += mask;
    qs[0] = low & ~(2U * mask - 1U);
    double dx = qs[--x_size];
    while (x_size > 0)
        dx = dx * BASE + qs[--x_size];
    scratch_free(small, xs);
    if (shift + x_bits >= DBL_MAX_EXP && (shift + x_bits > DBL_MAX_EXP || dx == ldexp(1.0, (int)x_bits))) {
        *out = 0.0;
        return SNK_ERR_FLOAT_OVERFLOW;
    }
    const double r = ldexp(dx, (int)shift);
    *out = negate ? -r : r;
    return SNK_OK;
}

// -- text --------------------------------------------------------------------------------

snk_status snk_int_decimal_begin(snk_int_decimal* d, snk_word a)
{
    view v;
    view_word(&v, a);
    const size_t size_a = v.m.n;
    d->length = 0;
    d->count = 0;
    d->parts = d->small;
    d->negative = v.sign < 0;
    // the quick bound before the work: 10/3 > log2(10), so this many digits is too many
    enum { THRESHOLD = 640 };   // _PY_LONG_MAX_STR_DIGITS_THRESHOLD
    if (size_a >= 10 * THRESHOLD / (3 * SHIFT) + 2 && SNK_INT_MAX_STR_DIGITS / (3 * SHIFT) <= (size_a - 11) / 10)
        return SNK_ERR_TOO_MANY_DIGITS;
    // base 10**9 digits (Knuth 4.4, method 1b)
    enum { D = (33 * DECIMAL_SHIFT) / (10 * SHIFT - 33 * DECIMAL_SHIFT) };
    uint32_t* parts = d->parts = scratch_new(d->small, sizeof d->small / sizeof d->small[0], 1 + size_a + size_a / D);
    size_t size = 0;
    for (size_t i = size_a; i-- > 0;) {
        digit hi = v.m.d[i];
        for (size_t j = 0; j < size; j++) {
            const twodigits z = (twodigits)parts[j] << SHIFT | hi;
            hi = (digit)(z / DECIMAL_BASE);
            parts[j] = (digit)(z - (twodigits)hi * DECIMAL_BASE);
        }
        while (hi) {
            parts[size++] = hi % DECIMAL_BASE;
            hi /= DECIMAL_BASE;
        }
    }
    if (size == 0)
        parts[size++] = 0;
    d->count = size;
    // the exact length
    size_t length = 1 + (size - 1) * DECIMAL_SHIFT;
    for (digit tenpow = 10, rem = parts[size - 1]; rem >= tenpow && tenpow < DECIMAL_BASE; tenpow *= 10)
        ++length;
    if (length > SNK_INT_MAX_STR_DIGITS) {
        scratch_free(d->small, parts);
        return SNK_ERR_TOO_MANY_DIGITS;
    }
    d->length = length + (d->negative ? 1 : 0);
    return SNK_OK;
}

void snk_int_decimal_finish(snk_int_decimal* d, char* out)
{
    char* p = out + d->length;
    size_t i = 0;
    for (; i < d->count - 1; i++) {
        uint32_t rem = d->parts[i];
        for (int j = 0; j < DECIMAL_SHIFT; j++) {
            *--p = (char)('0' + rem % 10);
            rem /= 10;
        }
    }
    uint32_t rem = d->parts[i];
    do {
        *--p = (char)('0' + rem % 10);
        rem /= 10;
    } while (rem != 0);
    if (d->negative)
        *--p = '-';
    scratch_free(d->small, d->parts);
}

static int base_bits(int base) { return base == 16 ? 4 : base == 8 ? 3 : 1; }

size_t snk_int_base_length(snk_word a, int base, bool prefix)
{
    const int bits = base_bits(base);
    const int64_t used = snk_int_bit_length(a);
    return (size_t)(used == 0 ? 1 : (used + bits - 1) / bits) + (prefix ? 2 : 0) + (snk_int_sign(a) < 0 ? 1 : 0);
}

// long_format_binary
void snk_int_base_write(snk_word a, int base, bool prefix, char* out)
{
    view v;
    view_word(&v, a);
    if (v.sign < 0)
        *out++ = '-';
    if (prefix) {
        *out++ = '0';
        *out++ = base == 16 ? 'x' : base == 8 ? 'o' : 'b';
    }
    if (v.m.n == 0) {
        *out = '0';
        return;
    }
    const int bits = base_bits(base);
    char* p = out + (bit_length_mag(v.m) + bits - 1) / bits;
    twodigits accum = 0;
    int accumbits = 0;
    for (size_t i = 0; i < v.m.n; ++i) {
        accum |= (twodigits)v.m.d[i] << accumbits;
        accumbits += SHIFT;
        do {
            *--p = "0123456789abcdef"[accum & (twodigits)(base - 1)];
            accumbits -= bits;
            accum >>= bits;
        } while (i < v.m.n - 1 ? accumbits >= bits : accum > 0);
    }
}
