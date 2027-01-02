// SPDX-License-Identifier: MIT AND PSF-2.0
// The runtime's core, bigint: Python's int of any size behind the tagged word
// (snakehead/core/bigint.hpp; docs/design/integers.md, task I1).
//
// Adapted from CPython 3.14's Objects/longobject.c: x_add, x_sub, x_mul (with its squaring),
// k_mul and k_lopsided_mul, v_iadd, v_isub, v_lshift, v_rshift, inplace_divrem1, x_divrem,
// long_hash, long_true_divide, long_to_decimal_string_internal (with its 4300-digit checks), long_format_binary,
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
//
// Mini-C++'s system profile (docs/design/mini-cpp.md): digits are read and written with get and
// put, over snakehead/low.hpp. A local's address is taken for a mag alone.
#include "snakehead/core/bigint.hpp"

#include <float.h>

#include "snakehead/low.hpp"

namespace snakehead::core::bigint {

using word = snk_word;
using digit = snk_digit;
using twodigits = uint64_t;
using stwodigits = int64_t;

constexpr int shift = snk_digit_bits;
constexpr digit digit_base = static_cast<digit>(1) << shift;
constexpr digit digit_mask = digit_base - 1;

// the cut-offs of CPython's algorithms
constexpr size_t karatsuba_cutoff = 70;
constexpr size_t karatsuba_square_cutoff = 2 * karatsuba_cutoff;
constexpr digit decimal_base = 1000000000;   // 10**9: nine decimal digits a part
constexpr size_t decimal_shift = 9;
// Operands under it compute on the stack (products by the schoolbook algorithm).
constexpr size_t stack_digits = 64;
static_assert(stack_digits <= karatsuba_cutoff);
static_assert(sizeof(snk_big) <= snk_big_header);

// The most digits a cell holds: its signed count is 32 bits, and its size in bytes a size_t.
constexpr size_t max_digits = (SIZE_MAX - 64) / sizeof(digit) < static_cast<size_t>(INT32_MAX) ? (SIZE_MAX - 64) / sizeof(digit)
                                                                                                : static_cast<size_t>(INT32_MAX);

static size_t min_size(size_t a, size_t b) { return a < b ? a : b; }
static size_t max_size(size_t a, size_t b) { return a > b ? a : b; }

// -- the word ----------------------------------------------------------------------------

constexpr int64_t small_min = -(static_cast<int64_t>(1) << 62);
constexpr int64_t small_max = (static_cast<int64_t>(1) << 62) - 1;
constexpr word false_word = 3;
constexpr word true_word = 7;

SNK_FORCE_INLINE bool is_small(word w) { return (w & 1) == 0; }
SNK_FORCE_INLINE bool both_small(word a, word b) { return ((a | b) & 1) == 0; }
SNK_FORCE_INLINE bool is_big(word w) { return (w & 3) == 1; }
SNK_FORCE_INLINE bool is_bool(word w) { return w == false_word || w == true_word; }
SNK_FORCE_INLINE bool fits_small(int64_t v) { return v >= small_min && v <= small_max; }
SNK_FORCE_INLINE word from_small(int64_t v) { return static_cast<word>(static_cast<uint64_t>(v) << 1); }
SNK_FORCE_INLINE int64_t small_value(word w) { return w >> 1; }
SNK_FORCE_INLINE int64_t value_of(word w) { return is_bool(w) ? (w == true_word ? 1 : 0) : small_value(w); }   // w not big
SNK_FORCE_INLINE snk_big* big_of(word w) { return low::as<snk_big>(low::pointer(static_cast<uintptr_t>(static_cast<uint64_t>(w - 1)))); }
SNK_FORCE_INLINE word word_of(const snk_big* b) { return static_cast<word>(low::address(b)) + 1; }
SNK_FORCE_INLINE uint64_t magnitude(int64_t v) { return v < 0 ? 0 - static_cast<uint64_t>(v) : static_cast<uint64_t>(v); }
SNK_FORCE_INLINE int sign_of(int64_t v) { return v < 0 ? -1 : v > 0 ? 1 : 0; }

static snk_int_result done(word w)
{
    snk_int_result r;
    r.value = w;
    r.status = SNK_OK;
    return r;
}
static snk_int_result failed(snk_status status)
{
    snk_int_result r;
    r.value = 0;
    r.status = status;
    return r;
}

// -- digits ------------------------------------------------------------------------------

// The i-th digit from d, and d from its i-th digit on
SNK_FORCE_INLINE digit get(const digit* d, size_t i) { return low::load<digit>(d, i); }
SNK_FORCE_INLINE void put(digit* d, size_t i, digit v) { low::store<digit>(d, i, v); }
SNK_FORCE_INLINE const digit* from(const digit* d, size_t i) { return low::at(d, i * sizeof(digit)); }
SNK_FORCE_INLINE digit* onto(digit* d, size_t i) { return low::at(d, i * sizeof(digit)); }
SNK_FORCE_INLINE void copy_digits(digit* z, const digit* d, size_t n) { low::copy(z, d, n * sizeof(digit)); }
SNK_FORCE_INLINE void zero_digits(digit* z, size_t n) { low::fill(z, 0, n * sizeof(digit)); }
SNK_FORCE_INLINE digit* digits_of(snk_big* b) { return low::as<digit>(low::at(low::as<char>(b), snk_big_header)); }

static int bit_length_digit(digit x) { return 32 - low::count_zeros(x); }

struct span {
    const digit* d;
    size_t n;
};

SNK_FORCE_INLINE span span_of(const digit* d, size_t n)
{
    span s;
    s.d = d;
    s.n = n;
    return s;
}

SNK_FORCE_INLINE size_t trim(const digit* d, size_t n)
{
    while (n > 0 && get(d, n - 1) == 0)
        --n;
    return n;
}

constexpr digit one_digit[1] = {1};
static span one() { return span_of(one_digit, 1); }

// A block of scratch digits, to give back
static digit* scratch(size_t n)
{
    if (n > max_digits)
        snk_rt_out_of_memory();
    digit* p = low::as<digit>(low::acquire(max_size(n, 1) * sizeof(digit)));
    if (p == nullptr)
        snk_rt_out_of_memory();
    return p;
}

// A magnitude outside the heap that grows: what a power, a gcd and an inverse compute with. It
// starts as {nullptr, 0, 0}.
struct mag {
    digit* d;
    size_t n;
    size_t room;
};

static span mag_span(const mag* m) { return span_of(m->d, m->n); }
static void mag_free(mag* m) { low::release(m->d); }
static void mag_swap(mag* a, mag* b)
{
    digit* d = a->d;
    const size_t n = a->n, room = a->room;
    a->d = b->d;
    a->n = b->n;
    a->room = b->room;
    b->d = d;
    b->n = n;
    b->room = room;
}
// Room for n digits, whatever it held; not null, for none either.
static digit* mag_room(mag* m, size_t n)
{
    if (n > m->room || m->d == nullptr) {
        low::release(m->d);
        m->d = scratch(n);
        m->room = max_size(n, 1);
    }
    return m->d;
}
static void mag_set(mag* m, span a)
{
    copy_digits(mag_room(m, a.n), a.d, a.n);
    m->n = a.n;
}

// A word read as a sign and a magnitude. A small word's digits are kept in the view itself, and
// view_span reads them there: it is given the view's own `small`.
struct view {
    const digit* d;   // null for a small word
    size_t n;
    int sign;
    digit small[3];
#if defined(_MSC_VER) && !defined(__clang__)
    // (MSVC 14.44, optimizing, leaves out the writes of `small` where it inlines this: int.to_bytes() gave what was on the stack.
    // So there the view is filled by a call)
    __declspec(noinline) explicit view(word w);
#endif
};

SNK_FORCE_INLINE void fill_view(view* v, word w)
{
    if (is_big(w)) {
        snk_big* b = big_of(w);
        const int64_t size = b->size;
        v->sign = size < 0 ? -1 : 1;
        v->d = digits_of(b);
        v->n = static_cast<size_t>(size < 0 ? -size : size);
        return;
    }
    const int64_t x = value_of(w);
    uint64_t u = magnitude(x);
    size_t n = 0;
    while (u != 0) {
        v->small[n] = static_cast<digit>(u & digit_mask);
        u >>= shift;
        ++n;
    }
    v->sign = sign_of(x);
    v->d = nullptr;
    v->n = n;
}

#if defined(_MSC_VER) && !defined(__clang__)
view::view(word w) { fill_view(this, w); }
SNK_FORCE_INLINE view view_of(word w) { return view(w); }
#else
SNK_FORCE_INLINE view view_of(word w)
{
    view v;
    fill_view(&v, w);
    return v;
}
#endif

SNK_FORCE_INLINE span view_span(const digit* d, const digit* small, size_t n) { return span_of(d != nullptr ? d : small, n); }

static void set_size(snk_big* b, int sign, size_t n)
{
    const int32_t size = static_cast<int32_t>(n);
    b->size = sign < 0 ? -size : size;
}

// A new cell with room for n digits, for an operation that writes its result there itself.
static snk_big* new_cell(size_t n)
{
    if (n > max_digits)
        snk_rt_out_of_memory();
    return snk_rt_big_new(n);
}

// The word of sign * m: small when it fits, else a new cell.
static word make(int sign, const digit* d, size_t size)
{
    const size_t n = trim(d, size);
    if (n == 0)
        return 0;
    if (n < 3 || (n == 3 && get(d, 2) <= 4)) {   // below 2**63: the value fits a uint64 first
        uint64_t u = 0;
        for (size_t i = n; i > 0; --i)
            u = (u << shift) | get(d, i - 1);
        // magnitudes up to 2**62 - 1, and 2**62 for a negative value
        const uint64_t limit = static_cast<uint64_t>(small_max) + (sign < 0 ? 1 : 0);
        if (u <= limit)
            return from_small(static_cast<int64_t>(sign < 0 ? 0 - u : u));
    }
    snk_big* b = new_cell(n);
    set_size(b, sign, n);
    copy_digits(digits_of(b), d, n);
    return word_of(b);
}

static word make_span(int sign, span m) { return make(sign, m.d, m.n); }

// Whether a result of n digits is too small for the cell r it was written in: under half of r's
// room. What keeps the value would keep the whole cell (a list of small differences of large ints),
// so it is copied to a cell of its own size.
static bool too_wide(const snk_big* r, size_t n) { return n < r->capacity / 2; }

// sign * the n digits at d, in a's cell where it is big, of the current heap and holds them
// without being too wide (snk_int_add_into and the others: a is the caller's to overwrite); else as
// make().
static word make_into(word a, int sign, const digit* d, size_t size)
{
    const size_t n = trim(d, size);
    if (n > 3 && is_big(a)) {
        snk_big* b = big_of(a);
        if (b->capacity >= n && !too_wide(b, n) && snk_rt_big_owned(b)) {
            copy_digits(digits_of(b), d, n);
            set_size(b, sign, n);
            return a;
        }
    }
    return make(sign, d, n);
}

// The n digits written in the new cell r (zeros on top allowed), of sign: r's word, or one of the
// value's own size, r given back, where that is small or much shorter than r.
static word settle_cell(snk_big* r, int sign, size_t size)
{
    const digit* z = digits_of(r);
    const size_t n = trim(z, size);
    if (n <= 3 || too_wide(r, n)) {   // small, perhaps
        const word w = make(sign, z, n);
        snk_rt_big_release(r);
        return w;
    }
    set_size(r, sign, n);
    return word_of(r);
}

// The same of digits that are in r, or on the stack where r is null
static word settle(snk_big* r, int sign, const digit* z, size_t n) { return r != nullptr ? settle_cell(r, sign, n) : make(sign, z, n); }

// -- magnitudes (longobject.c) ------------------------------------------------------------

static int cmp_digits(const digit* a, const digit* b, size_t n)
{
    for (size_t i = n; i > 0; --i) {
        const digit x = get(a, i - 1), y = get(b, i - 1);
        if (x != y)
            return x < y ? -1 : 1;
    }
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
    return static_cast<int64_t>(a.n - 1) * shift + bit_length_digit(get(a.d, a.n - 1));
}

// Two digits as one of 60 bits, and back
constexpr uint64_t pair_mask = (static_cast<uint64_t>(1) << 2 * shift) - 1;
SNK_FORCE_INLINE uint64_t get_pair(const digit* d, size_t i) { return get(d, i) | static_cast<uint64_t>(get(d, i + 1)) << shift; }
SNK_FORCE_INLINE void put_pair(digit* d, size_t i, uint64_t v)
{
    put(d, i, static_cast<digit>(v & digit_mask));
    put(d, i + 1, static_cast<digit>(v >> shift));
}

// x_add: |a| + |b|, a the longer, into z (a digit more than a; it may be a's own or b's): the
// digits' count, no zero on top
static size_t x_add_long(digit* z, span a, span b)
{
    digit carry = 0;
    size_t i = 0;
    uint64_t two = 0;
    for (; i + 1 < b.n; i += 2) {
        two += get_pair(a.d, i) + get_pair(b.d, i);
        put_pair(z, i, two & pair_mask);
        two >>= 2 * shift;
    }
    carry = static_cast<digit>(two);
    for (; i < b.n; ++i) {
        carry += get(a.d, i) + get(b.d, i);
        put(z, i, carry & digit_mask);
        carry >>= shift;
    }
    for (; i < a.n; ++i) {
        carry += get(a.d, i);
        put(z, i, carry & digit_mask);
        carry >>= shift;
    }
    put(z, i, carry);
    return trim(z, a.n + 1);
}
static size_t x_add(digit* z, span a, span b) { return a.n < b.n ? x_add_long(z, b, a) : x_add_long(z, a, b); }

// x_sub: |a| - |b| for |a| >= |b| into z (a.n digits; it may be a's own or b's): the digits' count
static size_t x_sub(digit* z, span a, span b)
{
    digit borrow = 0;
    size_t i = 0;
    uint64_t two = 0;
    for (; i + 1 < b.n; i += 2) {
        two = get_pair(a.d, i) - get_pair(b.d, i) - two;
        put_pair(z, i, two & pair_mask);
        two >>= 63;
    }
    borrow = static_cast<digit>(two);
    for (; i < b.n; ++i) {
        borrow = get(a.d, i) - get(b.d, i) - borrow;
        put(z, i, borrow & digit_mask);
        borrow >>= shift;
        borrow &= 1;   // keep only one sign bit
    }
    for (; i < a.n; ++i) {
        borrow = get(a.d, i) - borrow;
        put(z, i, borrow & digit_mask);
        borrow >>= shift;
        borrow &= 1;
    }
    return trim(z, a.n);
}

// A result written elsewhere: its sign and its digits' count
struct written {
    size_t n;
    int sign;
};
SNK_FORCE_INLINE written written_of(int sign, size_t n)
{
    written w;
    w.sign = sign;
    w.n = n;
    return w;
}

// sa * |a| + sb * |b| into z (a digit more than the longer of the two; it may be a's own or b's)
SNK_FORCE_INLINE written add_signed(digit* z, int sa, span a, int sb, span b)
{
    if (sa == 0) {
        low::move(z, b.d, b.n * sizeof(digit));
        return written_of(sb, b.n);
    }
    if (sb == 0) {
        low::move(z, a.d, a.n * sizeof(digit));
        return written_of(sa, a.n);
    }
    if (sa == sb)
        return written_of(sa, x_add(z, a, b));
    const int c = cmp_mag(a, b);
    if (c == 0)
        return written_of(0, 0);
    if (c > 0)
        return written_of(sa, x_sub(z, a, b));
    return written_of(sb, x_sub(z, b, a));
}

// v_iadd: x[0:m] += y[0:n], m >= n; the carry out
static digit v_iadd(digit* x, size_t m, const digit* y, size_t n)
{
    digit carry = 0;
    size_t i = 0;
    for (; i < n; ++i) {
        carry += get(x, i) + get(y, i);
        put(x, i, carry & digit_mask);
        carry >>= shift;
    }
    for (; carry != 0 && i < m; ++i) {
        carry += get(x, i);
        put(x, i, carry & digit_mask);
        carry >>= shift;
    }
    return carry;
}

// v_isub: x[0:m] -= y[0:n], m >= n; the borrow out
static digit v_isub(digit* x, size_t m, const digit* y, size_t n)
{
    digit borrow = 0;
    size_t i = 0;
    for (; i < n; ++i) {
        borrow = get(x, i) - get(y, i) - borrow;
        put(x, i, borrow & digit_mask);
        borrow >>= shift;
        borrow &= 1;
    }
    for (; borrow != 0 && i < m; ++i) {
        borrow = get(x, i) - borrow;
        put(x, i, borrow & digit_mask);
        borrow >>= shift;
        borrow &= 1;
    }
    return borrow;
}

// v_lshift: z[0:m] = a[0:m] << d (0 <= d < shift); the bits shifted out at the top
static digit v_lshift(digit* z, const digit* a, size_t m, int d)
{
    digit carry = 0;
    for (size_t i = 0; i < m; ++i) {
        const twodigits acc = (static_cast<twodigits>(get(a, i)) << d) | carry;
        put(z, i, static_cast<digit>(acc) & digit_mask);
        carry = static_cast<digit>(acc >> shift);
    }
    return carry;
}

// v_rshift: z[0:m] = a[0:m] >> d (0 <= d < shift); the bits shifted out at the bottom
static digit v_rshift(digit* z, const digit* a, size_t m, int d)
{
    digit carry = 0;
    const digit mask = (static_cast<digit>(1) << d) - 1;
    for (size_t i = m; i > 0; --i) {
        const twodigits acc = (static_cast<twodigits>(carry) << shift) | get(a, i - 1);
        carry = static_cast<digit>(acc) & mask;
        put(z, i - 1, static_cast<digit>(acc >> d));
    }
    return carry;
}

// -- products ----------------------------------------------------------------------------

static bool same_digits(span a, span b) { return a.d == b.d && a.n == b.n; }

// x_mul's squaring (HAC 14.16): |a| * |a| into z (2 * a.n digits, every one written)
static void x_square(digit* z, span a)
{
    zero_digits(z, 2 * a.n);
    for (size_t i = 0; i < a.n; ++i) {
        const twodigits f = get(a.d, i);
        digit* row = onto(z, 2 * i);
        twodigits carry = get(row, 0) + f * f;
        put(row, 0, static_cast<digit>(carry & digit_mask));
        carry >>= shift;
        const twodigits f2 = f << 1;
        const digit* rest = from(a.d, i);
        const size_t n = a.n - i;
        for (size_t j = 1; j < n; ++j) {
            carry += get(row, j) + get(rest, j) * f2;
            put(row, j, static_cast<digit>(carry & digit_mask));
            carry >>= shift;
        }
        if (carry != 0) {
            carry += get(row, n);
            put(row, n, static_cast<digit>(carry & digit_mask));
            carry >>= shift;
            if (carry != 0)
                put(row, n + 1, static_cast<digit>(carry));
        }
    }
}

// b * f into z's b.n digits, onto what they hold where `adds`: the carry out of them. f and the carry: 60 bits.
SNK_FORCE_INLINE uint64_t mul_row(digit* z, span b, uint64_t f, bool adds)
{
    // a product's low 60 bits meet the upper ones of the product before: at most two bits go on from one sum to the
    // next, so the products do not wait for each other
    uint64_t carry = 0, upper = 0;
    size_t j = 0;
    for (; j + 1 < b.n; j += 2) {
        const low::Wide w = low::mul_wide(f, get_pair(b.d, j));
        const uint64_t v = ((w.lo & pair_mask) + upper + (adds ? get_pair(z, j) : 0)) + carry;
        upper = w.hi << (64 - 2 * shift) | w.lo >> 2 * shift;
        carry = v >> 2 * shift;
        put_pair(z, j, v & pair_mask);
    }
    carry += upper;
    if (j < b.n) {   // (at most 2**90 - 1 in all)
        const low::Wide w = low::mul_wide(f, get(b.d, j));
        const uint64_t more = carry + (adds ? get(z, j) : 0);
        const uint64_t lo = w.lo + more;
        carry = (w.hi + (lo < more ? 1 : 0)) << (64 - shift) | lo >> shift;
        put(z, j, static_cast<digit>(lo & digit_mask));
    }
    return carry;
}

// x_mul: grade-school multiplication, squaring when a and b are the same digits, into z (a.n + b.n
// digits, whatever they hold, every one written)
static void x_mul(digit* z, span a, span b)
{
    if (same_digits(a, b)) {
        x_square(z, a);
        return;
    }
    if (a.n == 0) {
        zero_digits(z, b.n);
        return;
    }
    // the first row is written, each later one added to it, its last carry digits that no earlier
    // row reached: nothing to zero first
    const size_t odd = a.n & 1;
    if (odd != 0)
        put(z, b.n, static_cast<digit>(mul_row(z, b, get(a.d, 0), false)));
    for (size_t i = odd; i < a.n; i += 2) {
        digit* row = onto(z, i);
        put_pair(row, b.n, mul_row(row, b, get_pair(a.d, i), i != 0));
    }
}

// Whether the schoolbook algorithm multiplies operands of which the shorter has s digits
static bool is_school(size_t s, bool same) { return s <= (same ? karatsuba_square_cutoff : karatsuba_cutoff); }

// The scratch digits mul_digits takes for |a| * |b|: none for a schoolbook product. With l the
// longer operand of a balanced product, a level takes 4 * (l / 2 + 2) for its two sums and their
// product and passes the rest down, 4 * l and 12 a level in all; a lopsided one, of a shorter
// operand s, 2 * s for a slice's product, then what a product of s digits takes.
static size_t mul_scratch(size_t an, size_t bn, bool same)
{
    const size_t s = min_size(an, bn), l = max_size(an, bn);
    if (is_school(s, same))
        return 0;
    if (s > max_digits / 8 - 512)
        snk_rt_out_of_memory();
    return (2 * s <= l ? 6 * s : 4 * l) + 512;
}

static void mul_digits(digit* z, span a, span b, digit* w);

// k_lopsided_mul: b at least twice as long as a: b in slices as long as a
static void mul_lopsided(digit* z, span a, span b, digit* w)
{
    const size_t total = a.n + b.n;
    zero_digits(z, total);
    size_t done_digits = 0;
    while (done_digits < b.n) {
        const size_t take = min_size(b.n - done_digits, a.n);
        mul_digits(w, a, span_of(from(b.d, done_digits), take), onto(w, a.n + take));
        v_iadd(onto(z, done_digits), total - done_digits, w, a.n + take);
        done_digits += take;
    }
}

// k_mul: Karatsuba (Knuth 4.3.3), b the longer and shorter than twice a. a = ah * digit_base**sh + al,
// b the same; the products of the high halves and of the low ones side by side in z, then
// (ah + al) * (bh + bl) - ah * bh - al * bl added at sh.
static void mul_karatsuba(digit* z, span a, span b, bool same, digit* w)
{
    const size_t total = a.n + b.n, sh = b.n >> 1;
    const span al = span_of(a.d, sh), ah = span_of(from(a.d, sh), a.n - sh);
    const span bl = span_of(b.d, sh), bh = span_of(from(b.d, sh), b.n - sh);
    digit* high = onto(z, 2 * sh);
    mul_digits(z, al, bl, w);
    mul_digits(high, ah, bh, w);
    const size_t half = bh.n + 1;   // the longest half (sh is bh.n or one less), and a carry
    const span s1 = span_of(w, x_add(w, ah, al));
    span s2 = s1;
    if (!same) {
        digit* w2 = onto(w, half);
        s2 = span_of(w2, x_add(w2, bh, bl));
    }
    digit* t = onto(w, 2 * half);
    mul_digits(t, s1, s2, onto(t, 2 * half));
    const size_t nt = s1.n + s2.n;
    v_isub(t, nt, z, trim(z, 2 * sh));   // (each at most the product in t)
    v_isub(t, nt, high, trim(high, total - 2 * sh));
    v_iadd(onto(z, sh), total - sh, t, trim(t, nt));
}

// |a| * |b| into z (a.n + b.n digits, none of them an operand's, every one written), with the
// scratch digits w (mul_scratch of them).
static void mul_digits(digit* z, span x, span y, digit* w)
{
    const bool same = same_digits(x, y);
    const span a = x.n > y.n ? y : x, b = x.n > y.n ? x : y;
    if (is_school(a.n, same)) {
        x_mul(z, a, b);
        return;
    }
    // halves of round numbers have zeros on top
    const size_t an = trim(a.d, a.n), bn = same ? an : trim(b.d, b.n);
    if (an != a.n || bn != b.n) {
        zero_digits(onto(z, an + bn), a.n + b.n - an - bn);
        mul_digits(z, span_of(a.d, an), span_of(b.d, bn), w);
        return;
    }
    if (2 * a.n <= b.n)
        mul_lopsided(z, a, b, w);
    else
        mul_karatsuba(z, a, b, same, w);
}

// |a| * |b| into out, which is neither
static void mag_mul(mag* out, span a, span b, mag* work)
{
    digit* w = mag_room(work, mul_scratch(a.n, b.n, same_digits(a, b)));
    digit* z = mag_room(out, a.n + b.n);
    mul_digits(z, a, b, w);
    out->n = trim(z, a.n + b.n);
}

// -- divisions ---------------------------------------------------------------------------

// inplace_divrem1: z = a / n (z may be a, or null), the remainder; 0 < n < digit_base
SNK_FORCE_INLINE digit divrem1(digit* z, span a, digit n)
{
    twodigits rem = 0;
    if (z == nullptr) {
        for (size_t i = a.n; i > 0; --i)
            rem = ((rem << shift) | get(a.d, i - 1)) % n;
        return static_cast<digit>(rem);
    }
    for (size_t i = a.n; i > 0; --i) {
        const twodigits dividend = (rem << shift) | get(a.d, i - 1);
        const digit q = static_cast<digit>(dividend / n);
        rem = dividend - static_cast<twodigits>(q) * n;
        put(z, i - 1, q);
    }
    return static_cast<digit>(rem);
}

// Knuth's algorithm D (x_divrem's loop), in place: v (k + nw digits) by w (nw digits, two or
// more, the top one's top bit set), the top nw digits of v below w. The quotient's k digits go to
// a, which may be null; the remainder is left in v's low nw digits (those above hold nothing).
SNK_FORCE_INLINE void divide_knuth(digit* a, digit* v, size_t k, const digit* w, size_t nw)
{
    const digit wm1 = get(w, nw - 1);
    const digit wm2 = get(w, nw - 2);
    for (size_t j = k; j > 0; --j) {
        digit* vk = onto(v, j - 1);
        // the quotient digit's estimate, which may be one too large (rarely)
        const digit vtop = get(vk, nw);
        const twodigits vv = (static_cast<twodigits>(vtop) << shift) | get(vk, nw - 1);
        const digit v2 = get(vk, nw - 2);
        digit q = static_cast<digit>(vv / wm1);
        digit r = static_cast<digit>(vv % wm1);
        while (static_cast<twodigits>(wm2) * q > ((static_cast<twodigits>(r) << shift) | v2)) {
            --q;
            r += wm1;
            if (r >= digit_base)
                break;
        }
        // vk[0:nw+1] -= q * w[0:nw]
        int32_t zhi = 0;
        for (size_t i = 0; i < nw; ++i) {
            const stwodigits z = static_cast<int32_t>(get(vk, i)) + zhi - static_cast<stwodigits>(q) * static_cast<stwodigits>(get(w, i));
            put(vk, i, static_cast<digit>(z) & digit_mask);
            zhi = static_cast<int32_t>(z >> shift);
        }
        // add w back if q was too large
        if (static_cast<int32_t>(vtop) + zhi < 0) {
            digit c = 0;
            for (size_t i = 0; i < nw; ++i) {
                c += get(vk, i) + get(w, i);
                put(vk, i, c & digit_mask);
                c >>= shift;
            }
            --q;
        }
        if (a != nullptr)
            put(a, j - 1, q);
    }
}

// The recursive division (CPython 3.14's Lib/_pylong.py, _div2n1n and _div3n2n; Burnikel and
// Ziegler's), over whole digits and in place, below which divide_knuth divides: _DIV_LIMIT's
// 4000 bits.
constexpr size_t divide_limit = 134;

static void divide_3n2n(digit* q, digit* a, const digit* b, size_t h, digit* w);

// a (2 * n digits) by b (n digits, the top bit set), the top n digits of a below b: the
// quotient's n digits into q, the remainder left in a's low n digits. w: scratch, n digits and
// mul_scratch of two halves.
static void divide_2n1n(digit* q, digit* a, const digit* b, size_t n, digit* w)
{
    const size_t used = trim(a, 2 * n);
    if (used < n || (used == n && cmp_digits(a, b, n) < 0)) {
        zero_digits(q, n);
        return;
    }
    if ((n & 1) != 0 || used - n < divide_limit) {
        // (a digit more than the difference: the top n digits of what is divided are below b)
        const size_t k = min_size(used - n + 1, n);
        divide_knuth(q, a, k, b, n);
        zero_digits(onto(q, k), n - k);
        return;
    }
    const size_t h = n / 2;
    divide_3n2n(onto(q, h), onto(a, h), b, h, w);
    divide_3n2n(q, a, b, h, w);
}

// a (3 * h digits) by b (2 * h digits), the top 2 * h digits of a below b: the quotient's h
// digits into q, the remainder left in a's low 2 * h digits.
static void divide_3n2n(digit* q, digit* a, const digit* b, size_t h, digit* w)
{
    // the top two thirds by b's high half
    const digit* b1 = from(b, h);
    digit* a2 = onto(a, h);
    int32_t top = 0;   // the remainder's digit above 2 * h, which may be negative below
    if (cmp_digits(onto(a, 2 * h), b1, h) < 0) {
        divide_2n1n(q, a2, b1, h, w);
    } else {   // equal: digit_base**h - 1, and a2's low half + b1
        for (size_t i = 0; i < h; ++i)
            put(q, i, digit_mask);
        top = static_cast<int32_t>(v_iadd(a2, h, b1, h));
    }
    // less the quotient times b's low half, made not negative by taking b back (twice at most)
    mul_digits(w, span_of(q, h), span_of(b, h), onto(w, 2 * h));
    top -= static_cast<int32_t>(v_isub(a, 2 * h, w, 2 * h));
    while (top < 0) {
        v_isub(q, h, one_digit, 1);
        top += static_cast<int32_t>(v_iadd(a, 2 * h, b, 2 * h));
    }
}

// |a| by |b|, |a| >= |b|, b of more than divide_limit digits (_divmod_pos): the quotient into q
// (a.n - b.n + 1 digits; may be null), the remainder into r (b.n digits), zeros on top left.
static void divide_recursive(digit* q, digit* r, span a, span b)
{
    // b shifted to n digits, a power of two times at most divide_limit, its top bit set; a by as
    // much, in blocks of n digits
    size_t m = b.n;
    int twos = 0;
    while (m > divide_limit) {
        m = (m + 1) >> 1;
        ++twos;
    }
    const size_t n = m << twos;
    const size_t pad = n - b.n;
    const int d = shift - bit_length_digit(get(b.d, b.n - 1));
    const size_t used = a.n + pad + 1;
    const size_t blocks = (used + n - 1) / n;
    if (used > max_digits / 4 || n > max_digits / 16)
        snk_rt_out_of_memory();
    digit* bs = scratch(n + (blocks + 1) * n + n + n + mul_scratch(n / 2, n / 2, false));
    digit* as = onto(bs, n);
    digit* qs = onto(as, (blocks + 1) * n);
    digit* w = onto(qs, n);
    zero_digits(bs, pad);
    v_lshift(onto(bs, pad), b.d, b.n, d);
    zero_digits(as, (blocks + 1) * n);
    const digit carry = v_lshift(onto(as, pad), a.d, a.n, d);
    put(as, a.n + pad, carry);
    const size_t nq = a.n - b.n + 1;
    for (size_t i = blocks; i > 0; --i) {
        const size_t at = (i - 1) * n;
        divide_2n1n(qs, onto(as, at), bs, n, w);   // (the digits of a above are a remainder, below b)
        if (q != nullptr && at < nq)
            copy_digits(onto(q, at), qs, min_size(n, nq - at));
    }
    v_rshift(r, onto(as, pad), b.n, d);
    low::release(bs);
}

// The scratch digits divrem_digits takes for a schoolbook division
static size_t divide_scratch(size_t an, size_t bn) { return an + 1 + bn; }

// How many digits a division wrote: the quotient's (zeros on top left), the remainder's, and the
// remainder's sign
struct divided {
    size_t nq;
    size_t nr;
    int sign;
};

// x_divrem: |a| >= |b|, b of two digits or more. w's top digit gets its top bit set, v is shifted
// by as much. The quotient's digits' count.
SNK_FORCE_INLINE size_t divide_school(digit* q, digit* r, span a, span b, digit* w)
{
    digit* bs = onto(w, a.n + 1);
    const int d = shift - bit_length_digit(get(b.d, b.n - 1));
    v_lshift(bs, b.d, b.n, d);
    size_t k = a.n - b.n;
    const digit carry = v_lshift(w, a.d, a.n, d);
    if (carry != 0 || get(w, a.n - 1) >= get(bs, b.n - 1)) {
        put(w, a.n, carry);
        ++k;
    }
    divide_knuth(q, w, k, bs, b.n);
    v_rshift(r, w, b.n, d);
    return k;
}

// |a| = q * |b| + r, b not zero: the quotient into q (max(a.n - b.n + 1, 0) digits), null where
// it is not wanted, and the remainder into r (b.n digits). w: divide_scratch digits.
SNK_FORCE_INLINE divided divrem_digits(digit* q, digit* r, span a, span b, digit* w)
{
    divided c;
    c.sign = 1;
    if (cmp_mag(a, b) < 0) {
        copy_digits(r, a.d, a.n);
        c.nq = 0;
        c.nr = a.n;
        return c;
    }
    c.nq = a.n - b.n + 1;
    if (b.n == 1) {
        const digit rem = divrem1(q, a, get(b.d, 0));
        put(r, 0, rem);
    } else if (b.n > 300 && a.n > b.n + 150) {   // CPython's threshold (longobject.c, long_divrem)
        divide_recursive(q, r, a, b);
    } else {
        c.nq = divide_school(q, r, a, b, w);
    }
    c.nr = trim(r, b.n);
    return c;
}

// The same rounded toward minus infinity (l_divmod), of signed operands: q a digit longer than
// divrem_digits', its sign sa * sb; the remainder's sign sb or 0.
SNK_FORCE_INLINE divided fdivmod_digits(digit* q, digit* r, int sa, span a, int sb, span b, digit* w)
{
    divided c = divrem_digits(q, r, a, b, w);
    c.sign = c.nr == 0 ? 0 : sb;
    if (c.nr == 0 || sa == sb)
        return c;
    // rounded toward zero, floor is one below: |q| + 1, and |b| - |r| with b's sign
    c.nr = x_sub(r, b, span_of(r, c.nr));
    if (q != nullptr) {
        put(q, c.nq, 0);
        v_iadd(q, c.nq + 1, one_digit, 1);
    }
    c.nq += 1;
    return c;
}

// |a| % |b| into out, which is neither
static void mag_rem(mag* out, span a, span b, mag* work)
{
    digit* w = mag_room(work, divide_scratch(a.n, b.n));
    digit* r = mag_room(out, min_size(a.n, b.n));
    const divided c = divrem_digits(nullptr, r, a, b, w);
    out->n = c.nr;
}

// m made c - m where it is not zero (m below c)
static void mag_complement(mag* m, span c, mag* t)
{
    if (m->n == 0)
        return;
    digit* z = mag_room(t, c.n);
    t->n = x_sub(z, c, mag_span(m));
    mag_swap(m, t);
}

// -- gcd: Lehmer's algorithm (CPython 3.14's longobject.c, _PyLong_GCD) ----------------------

// The cofactors of a run of Euclid's steps on the top bits, and how many there were
struct cofactors {
    stwodigits a, b, c, d;
    int steps;
};

// The inner loop, on the top 2 * shift bits of a, of n digits (three or more), and the bits of b at
// the same places. The cofactors never grow past the digit mask.
static cofactors lehmer(const digit* a, size_t n, span b)
{
    const int nbits = bit_length_digit(get(a, n - 1));
    uint64_t top = (static_cast<uint64_t>(get(a, n - 1)) << (2 * shift - nbits)) | (static_cast<uint64_t>(get(a, n - 2)) << (shift - nbits))
                 | (get(a, n - 3) >> nbits);
    stwodigits x = static_cast<stwodigits>(top);
    top = 0;
    if (b.n >= n - 2)
        top |= get(b.d, n - 3) >> nbits;
    if (b.n >= n - 1)
        top |= static_cast<uint64_t>(get(b.d, n - 2)) << (shift - nbits);
    if (b.n >= n)
        top |= static_cast<uint64_t>(get(b.d, n - 1)) << (2 * shift - nbits);
    stwodigits y = static_cast<stwodigits>(top);
    cofactors k;
    k.a = 1;
    k.b = 0;
    k.c = 0;
    k.d = 1;
    k.steps = 0;
    while (y != k.c) {
        const stwodigits q = (x + (k.a - 1)) / (y - k.c);
        const stwodigits s = k.b + q * k.d;
        const stwodigits t = x - q * y;
        if (s > t)
            break;
        x = y;
        y = t;
        const stwodigits u = k.a + q * k.c;
        k.a = k.d;
        k.b = k.c;
        k.c = s;
        k.d = u;
        k.steps += 1;
    }
    return k;
}

// Those steps on the whole of a and b, into c and d (a.n digits each): A*a - B*b and D*b - C*a
// where they are even, A*b - B*a and D*a - C*b where they are odd.
static void combine(digit* c, digit* d, span a, span b, cofactors k)
{
    const bool odd = (k.steps & 1) != 0;
    const stwodigits ca = odd ? -k.b : k.a, cb = odd ? -k.a : k.b;
    const stwodigits da = odd ? -k.d : k.c, db = odd ? -k.c : k.d;
    stwodigits c_carry = 0, d_carry = 0;
    size_t i = 0;
    for (; i < b.n; ++i) {
        const stwodigits x = get(a.d, i), y = get(b.d, i);
        // (a term at a time: clang 18 moves registers about for the two in one expression)
        c_carry += ca * x;
        c_carry -= cb * y;
        d_carry += db * y;
        d_carry -= da * x;
        put(c, i, static_cast<digit>(c_carry & digit_mask));
        put(d, i, static_cast<digit>(d_carry & digit_mask));
        c_carry >>= shift;
        d_carry >>= shift;
    }
    for (; i < a.n; ++i) {
        const stwodigits x = get(a.d, i);
        c_carry += ca * x;
        d_carry -= da * x;
        put(c, i, static_cast<digit>(c_carry & digit_mask));
        put(d, i, static_cast<digit>(d_carry & digit_mask));
        c_carry >>= shift;
        d_carry >>= shift;
    }
}

// a and b, and c, d and work, scratch: the gcd in *a
static void gcd_mag(mag* a, mag* b, mag* c, mag* d, mag* work)
{
    if (cmp_mag(mag_span(a), mag_span(b)) < 0)
        mag_swap(a, b);
    while (a->n > 2) {
        const size_t size_a = a->n, size_b = b->n;
        if (size_b == 0)
            return;
        const cofactors k = lehmer(a->d, size_a, mag_span(b));
        if (k.steps == 0) {   // no progress: a Euclidean step
            mag_rem(c, mag_span(a), mag_span(b), work);
            mag_swap(a, b);
            mag_swap(b, c);
            continue;
        }
        digit* cd = mag_room(c, size_a);
        digit* dd = mag_room(d, size_a);
        combine(cd, dd, mag_span(a), mag_span(b), k);
        c->n = trim(cd, size_a);
        d->n = trim(dd, size_a);
        mag_swap(a, c);
        mag_swap(b, d);
    }
    // a fits 60 bits, so b does: Euclid on machine words
    twodigits x = 0, y = 0;
    for (size_t i = a->n; i > 0; --i)
        x = (x << shift) | get(a->d, i - 1);
    for (size_t i = b->n; i > 0; --i)
        y = (y << shift) | get(b->d, i - 1);
    while (y != 0) {
        const twodigits t = y;
        y = x % y;
        x = t;
    }
    digit* z = mag_room(a, 2);
    put(z, 0, static_cast<digit>(x & digit_mask));
    put(z, 1, static_cast<digit>(x >> shift));
    a->n = trim(z, 2);
}

// -- making words ------------------------------------------------------------------------

static word from_magnitude(int sign, uint64_t u)
{
    digit d[3];
    d[0] = static_cast<digit>(u & digit_mask);
    d[1] = static_cast<digit>((u >> shift) & digit_mask);
    d[2] = static_cast<digit>(u >> (2 * shift));
    return make(sign, d, 3);
}

SNK_FORCE_INLINE word from_i64(int64_t v) { return fits_small(v) ? from_small(v) : from_magnitude(sign_of(v), magnitude(v)); }

static digit digit_of(char c)
{
    const int v = c <= '9' ? c - '0' : c >= 'a' ? c - 'a' + 10 : c - 'A' + 10;
    return static_cast<digit>(v);
}

// long_from_binary_base: the bits of each character, from the least significant, into z: their count
static size_t digits_of_binary(digit* z, const char* text, size_t size, int char_bits)
{
    size_t n = 0;
    twodigits accum = 0;
    int accumbits = 0;
    for (size_t i = size; i > 0; --i) {
        accum |= static_cast<twodigits>(digit_of(low::load<char>(text, i - 1))) << accumbits;
        accumbits += char_bits;
        if (accumbits >= shift) {
            put(z, n, static_cast<digit>(accum & digit_mask));
            ++n;
            accum >>= shift;
            accumbits -= shift;
        }
    }
    if (accumbits != 0) {
        put(z, n, static_cast<digit>(accum));
        ++n;
    }
    return n;
}

// long_from_non_binary_base: z = z * base**width + the next characters' value
static size_t digits_of_text(digit* z, const char* text, size_t size, twodigits base, size_t width)
{
    size_t n = 0;
    size_t i = 0;
    while (i < size) {
        twodigits c = 0, mult = 1;
        const size_t stop = min_size(i + width, size);
        for (; i < stop; ++i) {
            c = c * base + digit_of(low::load<char>(text, i));
            mult *= base;
        }
        for (size_t j = 0; j < n; ++j) {
            c += get(z, j) * mult;
            put(z, j, static_cast<digit>(c & digit_mask));
            c >>= shift;
        }
        if (c != 0) {   // (below mult, so below digit_base)
            put(z, n, static_cast<digit>(c));
            ++n;
        }
    }
    return n;
}

// -- doubles -----------------------------------------------------------------------------

constexpr uint64_t mantissa_mask = (static_cast<uint64_t>(1) << 52) - 1;
static double infinity() { return low::double_of(static_cast<uint64_t>(0x7FF) << 52); }

// x * 2**e: exact, but that a result past the range is an infinity; the caller's x has no more bits
// than the result can keep. -1100 < e < 1024.
static double scale(double x, int64_t e)
{
    if (e < -1000)
        return x * low::double_of(static_cast<uint64_t>(1023 - 600) << 52) * low::double_of(static_cast<uint64_t>(1023 + e + 600) << 52);
    return x * low::double_of(static_cast<uint64_t>(1023 + e) << 52);
}

static bool is_nan(double x) { return x != x; }
static bool is_infinite(double x) { return x == infinity() || x == -infinity(); }

// PyLong_FromDouble's digits: the magnitude of x toward zero, x finite, into z: their count
constexpr size_t double_digits = DBL_MAX_EXP / shift + 1;
static size_t digits_of_double(digit* z, double x)
{
    const uint64_t bits = low::bits_of(x);
    const int e = static_cast<int>((bits >> 52) & 0x7FF) - 1023;   // |x| = 1.m * 2**e
    if (e < 0)
        return 0;
    const uint64_t m = (bits & mantissa_mask) | (static_cast<uint64_t>(1) << 52);
    size_t below = 0;   // the digits under the mantissa's
    uint64_t lo = 0, hi = 0;   // the mantissa from digit `below` on: 60 bits, and what is above
    if (e <= 52) {
        lo = m >> (52 - e);
        hi = lo >> (2 * shift);
    } else {
        below = static_cast<size_t>((e - 52) / shift);
        const int up = (e - 52) % shift;
        lo = m << up;   // (its bits above 63 are hi's)
        hi = m >> (2 * shift - up);
    }
    zero_digits(z, below);
    put(z, below, static_cast<digit>(lo & digit_mask));
    if (e < shift)
        return trim(z, below + 1);
    put(z, below + 1, static_cast<digit>((lo >> shift) & digit_mask));
    if (hi != 0) {
        put(z, below + 2, static_cast<digit>(hi));
        return below + 3;
    }
    return trim(z, below + 2);
}

// -- reading words -----------------------------------------------------------------------

static uint64_t low_u64(span m)
{
    uint64_t u = 0;
    for (size_t i = min_size(m.n, 3); i > 0; --i)
        u = (u << shift) | get(m.d, i - 1);
    return u;
}

static int word_sign(word w)
{
    if (is_big(w))
        return big_of(w)->size < 0 ? -1 : 1;
    return sign_of(value_of(w));
}

static snk_int_i64 to_i64(word w)
{
    snk_int_i64 r;
    r.value = 0;
    r.fits = false;
    if (!is_big(w)) {
        r.value = value_of(w);
        r.fits = true;
        return r;
    }
    const view v = view_of(w);
    const span m = span_of(v.d, v.n);
    if (bit_length_mag(m) > 64)
        return r;
    const uint64_t u = low_u64(m);
    if (u > static_cast<uint64_t>(INT64_MAX) + (v.sign < 0 ? 1 : 0))
        return r;
    r.value = static_cast<int64_t>(v.sign < 0 ? 0 - u : u);
    r.fits = true;
    return r;
}

static uint64_t low_bits(word w)
{
    const view v = view_of(w);
    const uint64_t u = low_u64(view_span(v.d, v.small, v.n));
    return v.sign < 0 ? 0 - u : u;
}

// -- arithmetic --------------------------------------------------------------------------

// sa * |a| + sb * |b|, written in the result's cell
static word sum_in_cell(int sa, span a, int sb, span b)
{
    snk_big* r = new_cell(max_size(a.n, b.n) + 1);
    const written w = add_signed(digits_of(r), sa, a, sb, b);
    return settle_cell(r, w.sign, w.n);
}

// a + sign_b * b, one of them not small
SNK_FORCE_INLINE word add_words(word a, word b, int sign_b)
{
    const view x = view_of(a), y = view_of(b);
    const span xm = view_span(x.d, x.small, x.n), ym = view_span(y.d, y.small, y.n);
    if (xm.n < stack_digits && ym.n < stack_digits) {
        digit z[stack_digits + 1];
        const written w = add_signed(z, x.sign, xm, y.sign * sign_b, ym);
        return make(w.sign, z, w.n);
    }
    return sum_in_cell(x.sign, xm, y.sign * sign_b, ym);
}

// add_words in a's cell, a big
SNK_FORCE_INLINE word add_words_into(word a, word b, int sign_b)
{
    const view x = view_of(a), y = view_of(b);
    const span xm = view_span(x.d, x.small, x.n), ym = view_span(y.d, y.small, y.n);
    if (xm.n < stack_digits && ym.n < stack_digits) {
        digit z[stack_digits + 1];
        const written w = add_signed(z, x.sign, xm, y.sign * sign_b, ym);
        return make_into(a, w.sign, z, w.n);
    }
    snk_big* r = big_of(a);
    if (r->capacity <= max_size(xm.n, ym.n) || !snk_rt_big_owned(r))
        return sum_in_cell(x.sign, xm, y.sign * sign_b, ym);
    digit* z = digits_of(r);
    const written w = add_signed(z, x.sign, xm, y.sign * sign_b, ym);
    if (w.n <= 3 || too_wide(r, w.n))   // (the caller gives a's cell back)
        return make(w.sign, z, w.n);
    set_size(r, w.sign, w.n);
    return a;
}

// The product of two magnitudes, not zero, written in its cell
static word product_in_cell(int sign, span a, span b)
{
    snk_big* r = new_cell(a.n + b.n);
    const size_t nw = mul_scratch(a.n, b.n, same_digits(a, b));
    digit* w = nw != 0 ? scratch(nw) : nullptr;
    mul_digits(digits_of(r), a, b, w);
    low::release(w);
    return settle_cell(r, sign, a.n + b.n);
}

// into: a's cell may take the result
SNK_FORCE_INLINE word mul_words(word a, word b, bool into)
{
    const view x = view_of(a), y = view_of(b);
    const span xm = view_span(x.d, x.small, x.n), ym = view_span(y.d, y.small, y.n);
    const int sign = x.sign * y.sign;
    if (sign == 0)
        return 0;
    if (xm.n < stack_digits && ym.n < stack_digits) {
        digit z[2 * stack_digits];
        const bool swap = xm.n > ym.n;
        x_mul(z, swap ? ym : xm, swap ? xm : ym);
        return into ? make_into(a, sign, z, xm.n + ym.n) : make(sign, z, xm.n + ym.n);
    }
    return product_in_cell(sign, xm, ym);
}

static word negated(word a)
{
    if (is_small(a) && a != from_small(small_min))
        return from_small(-small_value(a));
    const view x = view_of(a);
    return make_span(-x.sign, view_span(x.d, x.small, x.n));
}

static snk_int_division divided_words(word quo, word rem, snk_status status)
{
    snk_int_division d;
    d.quo = quo;
    d.rem = rem;
    d.status = status;
    return d;
}

// a division past the stack: the quotient written in its cell, the remainder in scratch
// a // b by their top 60 bits, where these tell it (a quotient of few bits): a is n digits, three or more, b no longer
struct top_quotient {
    int64_t value;
    bool known;
};
static top_quotient quotient_of_tops(bool negative, span a, span b)
{
    top_quotient c;
    c.value = 0;
    c.known = false;
    const size_t n = a.n;
    if (n < 3 || b.n > n || b.n + 1 < n)
        return c;
    // the same bits of both: a is in [x, x + 1) and b in [y, y + 1), of one scale
    const int s = bit_length_digit(get(a.d, n - 1));
    const uint64_t bt = b.n == n ? get(b.d, n - 1) : 0;
    const uint64_t x = get_pair(a.d, n - 2) << (shift - s) | get(a.d, n - 3) >> s;
    const uint64_t y = (bt << shift | get(b.d, n - 2)) << (shift - s) | get(b.d, n - 3) >> s;
    if (y == 0 || bt >> s != 0)
        return c;
    const uint64_t q = x / (y + 1);   // (a / b is above x / (y + 1), so never q itself)
    if (q != (x + 1) / y)
        return c;
    c.value = negative ? -static_cast<int64_t>(q) - 1 : static_cast<int64_t>(q);
    c.known = true;
    return c;
}

static snk_int_division divide_large(int sa, span a, int sb, span b, bool want_quo, bool want_rem)
{
    if (sa * sb >= 0 && cmp_mag(a, b) < 0)   // 0 and a itself
        return divided_words(0, want_rem ? make_span(sa, a) : 0, SNK_OK);
    if (want_quo && !want_rem) {
        const top_quotient t = quotient_of_tops(sa != sb, a, b);
        if (t.known)
            return divided_words(from_i64(t.value), 0, SNK_OK);
    }
    snk_big* cell = want_quo ? new_cell((a.n < b.n ? 0 : a.n - b.n + 1) + 1) : nullptr;
    digit* q = cell != nullptr ? digits_of(cell) : nullptr;
    digit* r = scratch(b.n + divide_scratch(a.n, b.n));
    const divided c = fdivmod_digits(q, r, sa, a, sb, b, onto(r, b.n));
    const word rem = want_rem ? make(c.sign, r, c.nr) : 0;
    low::release(r);
    return divided_words(cell != nullptr ? settle_cell(cell, sa * sb, c.nq) : 0, rem, SNK_OK);
}

SNK_FORCE_INLINE snk_int_division divide_words(word a, word b, bool want_quo, bool want_rem)
{
    if (both_small(a, b) && b != 0) {
        // both at most 2**62 in magnitude: the division cannot overflow
        const int64_t p = small_value(a), q = small_value(b);
        int64_t d = p / q, m = p % q;
        if (m != 0 && ((m < 0) != (q < 0))) {
            d -= 1;
            m += q;
        }
        // (small_min // -1 leaves the small range)
        return divided_words(want_quo ? from_i64(d) : 0, from_small(m), SNK_OK);
    }
    const view x = view_of(a), y = view_of(b);
    if (y.sign == 0)
        return divided_words(0, 0, SNK_ERR_ZERO_DIVISION);
    const span xm = view_span(x.d, x.small, x.n), ym = view_span(y.d, y.small, y.n);
    if (xm.n < stack_digits && ym.n < stack_digits) {
        digit q[stack_digits + 1];
        digit r[stack_digits];
        digit w[2 * stack_digits];
        const divided c = fdivmod_digits(want_quo ? q : nullptr, r, x.sign, xm, y.sign, ym, w);
        const word rem = want_rem ? make(c.sign, r, c.nr) : 0;
        const word quo = want_quo ? make(x.sign * y.sign, q, c.nq) : 0;
        return divided_words(quo, rem, SNK_OK);
    }
    return divide_large(x.sign, xm, y.sign, ym, want_quo, want_rem);
}

static snk_int_result one_of(word value, snk_status status)
{
    snk_int_result r;
    r.value = value;
    r.status = status;
    return r;
}

// |a| << n into z (a.n + n / shift + 1 digits): their count
SNK_FORCE_INLINE size_t shl_digits(digit* z, span a, uint64_t n)
{
    const size_t digits = static_cast<size_t>(n / shift);
    zero_digits(z, digits);
    const digit carry = v_lshift(onto(z, digits), a.d, a.n, static_cast<int>(n % shift));
    put(z, a.n + digits, carry);
    return trim(z, a.n + digits + 1);
}

// |a| >> n toward zero into z (a.n - n / shift digits, one at least)
struct shifted {
    size_t n;    // their count
    bool lost;   // a bit shifted out was set
};
static shifted shr_digits(digit* z, span a, uint64_t n)
{
    shifted s;
    s.n = 0;
    s.lost = a.n > 0;
    if (n / shift >= a.n)
        return s;
    const size_t digits = static_cast<size_t>(n / shift);
    const digit out = v_rshift(z, from(a.d, digits), a.n - digits, static_cast<int>(n % shift));
    s.lost = out != 0 || trim(a.d, digits) != 0;
    s.n = trim(z, a.n - digits);
    return s;
}

// A shift's count: SNK_ERR_SHIFT_TOO_LARGE past 64 bits
struct shift_count {
    uint64_t value;
    snk_status status;
};
SNK_FORCE_INLINE shift_count count_of(word n)
{
    const snk_int_i64 v = to_i64(n);
    shift_count c;
    c.value = static_cast<uint64_t>(v.value);
    c.status = word_sign(n) < 0 ? SNK_ERR_NEGATIVE_SHIFT : v.fits ? SNK_OK : SNK_ERR_SHIFT_TOO_LARGE;
    return c;
}

// -- & | ^ (long_bitwise): on infinite two's complements ------------------------------------

enum class bit_op : int32_t { and_, or_, xor_ };

SNK_FORCE_INLINE uint64_t bits_op(bit_op op, uint64_t x, uint64_t y) { return op == bit_op::and_ ? x & y : op == bit_op::or_ ? x | y : x ^ y; }

// op of two magnitudes, into z (as many digits as the longer): their count
SNK_FORCE_INLINE size_t bitwise_digits(digit* z, bit_op op, span a, span b)
{
    const span lo = a.n < b.n ? a : b, hi = a.n < b.n ? b : a;
    for (size_t i = 0; i < lo.n; ++i)
        put(z, i, static_cast<digit>(bits_op(op, get(hi.d, i), get(lo.d, i))));
    if (op == bit_op::and_)
        return lo.n;
    copy_digits(onto(z, lo.n), from(hi.d, lo.n), hi.n - lo.n);
    return hi.n;
}

// The same with a negative operand, digit by digit through the two's complements, into z (a digit
// more than the longer)
SNK_FORCE_INLINE written bitwise_signed(digit* z, bit_op op, int sa, span a, int sb, span b)
{
    const size_t n = max_size(a.n, b.n) + 1;
    const digit fa = sa < 0 ? digit_mask : 0, fb = sb < 0 ? digit_mask : 0;
    const digit fz = static_cast<digit>(bits_op(op, fa, fb));
    // -v is ~v + 1, for an operand and for the result
    digit ca = fa & 1, cb = fb & 1, cz = fz & 1;
    for (size_t i = 0; i < n; ++i) {
        const digit x = ((i < a.n ? get(a.d, i) : 0) ^ fa) + ca, y = ((i < b.n ? get(b.d, i) : 0) ^ fb) + cb;
        ca = x >> shift;
        cb = y >> shift;
        const digit r = ((static_cast<digit>(bits_op(op, x, y)) & digit_mask) ^ fz) + cz;
        cz = r >> shift;
        put(z, i, r & digit_mask);
    }
    return written_of(fz != 0 ? -1 : 1, n);
}

SNK_FORCE_INLINE word bitwise(word a, word b, bit_op op)
{
    if (is_bool(a) && is_bool(b))
        return bits_op(op, a == true_word ? 1 : 0, b == true_word ? 1 : 0) != 0 ? true_word : false_word;
    if (both_small(a, b))
        return static_cast<word>(bits_op(op, static_cast<uint64_t>(a), static_cast<uint64_t>(b)));
    // a big one & a small one not negative: within the small one's bits, the big one's low
    // 64 bits in two's complement
    if (op == bit_op::and_ && (is_small(a) || is_small(b))) {
        const word s = is_small(a) ? a : b, other = is_small(a) ? b : a;
        if (s >= 0 && !is_bool(other))
            return from_small(static_cast<int64_t>(low_bits(other) & static_cast<uint64_t>(small_value(s))));
    }
    const view x = view_of(a), y = view_of(b);
    const span xm = view_span(x.d, x.small, x.n), ym = view_span(y.d, y.small, y.n);
    const bool positive = x.sign >= 0 && y.sign >= 0;
    const size_t longer = max_size(xm.n, ym.n);
    const size_t room = !positive ? longer + 1 : op == bit_op::and_ ? min_size(xm.n, ym.n) : longer;
    digit small[stack_digits + 1];
    // (| of non-negative ints, one of more than 3 digits, is big and of the longer's size: written
    // in its cell at once)
    const bool in_cell = room > stack_digits + 1 || (op == bit_op::or_ && positive && longer > 3);
    snk_big* cell = in_cell ? new_cell(room) : nullptr;
    digit* z = in_cell ? digits_of(cell) : small;
    const written w = positive ? written_of(1, bitwise_digits(z, op, xm, ym)) : bitwise_signed(z, op, x.sign, xm, y.sign, ym);
    return settle(cell, w.sign, z, w.n);
}

// -- powers ------------------------------------------------------------------------------

// long_invmod: the inverse of a (of sign sa) modulo c, c > 1, by Euclid's algorithm, into out,
// below c; false where there is none.
static bool inverse(mag* out, int sa, span a, span c, mag* work)
{
    // x = b * a, y = d * a modulo c, by magnitudes: the signs of b and d alternate
    mag x = {nullptr, 0, 0}, y = {nullptr, 0, 0}, b = {nullptr, 0, 0}, d = {nullptr, 0, 0};
    mag q = {nullptr, 0, 0}, r = {nullptr, 0, 0}, t = {nullptr, 0, 0};
    mag_rem(&x, a, c, work);
    if (sa < 0)
        mag_complement(&x, c, &t);
    mag_set(&y, c);
    mag_set(&b, one());
    int sb = 1;   // b's sign; d's is the other
    while (y.n != 0) {
        digit* w = mag_room(work, divide_scratch(x.n, y.n));
        digit* qd = mag_room(&q, x.n + 1);
        digit* rd = mag_room(&r, y.n);
        const divided k = divrem_digits(qd, rd, mag_span(&x), mag_span(&y), w);
        q.n = trim(qd, k.nq);
        r.n = k.nr;
        mag_swap(&x, &y);
        mag_swap(&y, &r);
        // b, d = d, b - q * d: of opposite signs, so |b| + q * |d|
        mag_mul(&t, mag_span(&q), mag_span(&d), work);
        digit* sum = mag_room(&r, max_size(t.n, b.n) + 1);
        r.n = x_add(sum, mag_span(&t), mag_span(&b));
        mag_swap(&b, &d);
        mag_swap(&d, &r);
        sb = -sb;
    }
    const bool found = x.n == 1 && get(x.d, 0) == 1;
    if (found) {
        mag_rem(out, mag_span(&b), c, work);
        if (sb < 0)
            mag_complement(out, c, &t);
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

// -- floats ------------------------------------------------------------------------------

static snk_int_float float_of(double x)
{
    snk_int_float r;
    r.value = x;
    r.status = SNK_OK;
    return r;
}
static snk_int_float no_float(snk_status status)
{
    snk_int_float r;
    r.value = 0.0;
    r.status = status;
    return r;
}

// A magnitude's top 64 bits, the lowest set as well where a bit below them is, so that a double
// is rounded from them once, half to even; the bits below them (0 for 64 bits or less).
struct top_bits {
    uint64_t bits;
    int64_t below;
};
SNK_FORCE_INLINE top_bits top_of(span a)
{
    top_bits t;
    t.below = bit_length_mag(a) - 64;
    if (t.below <= 0) {
        t.below = 0;
        t.bits = low_u64(a);
        return t;
    }
    const size_t at = static_cast<size_t>(t.below / shift);
    const int bit = static_cast<int>(t.below % shift);
    // digit `at` from `bit` on, then the two or three above it: 90 - bit bits in three digits
    const digit lowest = get(a.d, at);
    uint64_t u = static_cast<uint64_t>(lowest >> bit) | (static_cast<uint64_t>(get(a.d, at + 1)) << (shift - bit))
               | (static_cast<uint64_t>(get(a.d, at + 2)) << (2 * shift - bit));
    if (bit > 3 * shift - 64)
        u |= static_cast<uint64_t>(get(a.d, at + 3)) << (3 * shift - bit);
    const bool lost = (lowest & ((static_cast<digit>(1) << bit) - 1)) != 0 || trim(a.d, at) != 0;
    t.bits = u | (lost ? 1 : 0);
    return t;
}

// Whether the magnitude is below 2**DBL_MANT_DIG, so a double exactly; and a double from digits
constexpr size_t mant_dig_digits = DBL_MANT_DIG / shift;
constexpr int mant_dig_bits = DBL_MANT_DIG % shift;
static bool is_exact(span s) { return s.n <= mant_dig_digits || (s.n == mant_dig_digits + 1 && get(s.d, mant_dig_digits) >> mant_dig_bits == 0); }
static double double_of_digits(span s)
{
    double x = 0.0;
    for (size_t i = s.n; i > 0; --i)
        x = x * digit_base + get(s.d, i - 1);
    return x;
}

// long_true_divide's rounding: the quotient's digits (their count nq, above zero), times 2**e,
// inexact where something was left out below them
static snk_int_float rounded_quotient(digit* q, size_t nq, int64_t e, bool inexact, bool negate)
{
    const span x = span_of(q, nq);
    const int64_t bits = bit_length_mag(x);
    const int64_t least = DBL_MIN_EXP - e;
    const int64_t extra = (bits > least ? bits : least) - DBL_MANT_DIG;
    // round the low digit in place, half to even
    const digit mask = static_cast<digit>(1) << (extra - 1);
    digit lowest = get(q, 0) | (inexact ? 1 : 0);
    if ((lowest & mask) != 0 && (lowest & (3 * mask - 1)) != 0)
        lowest += mask;
    put(q, 0, lowest & ~(2 * mask - 1));
    const double r = double_of_digits(x);   // (its value at most 2**bits)
    if (e + bits >= DBL_MAX_EXP && (e + bits > DBL_MAX_EXP || r == scale(1.0, bits)))
        return no_float(SNK_ERR_FLOAT_OVERFLOW);
    const double y = scale(r, e);
    return float_of(negate ? -y : y);
}

static int base_bits(int base) { return base == 16 ? 4 : base == 8 ? 3 : 1; }

constexpr char hex_digits[17] = "0123456789abcdef";

// -- the interface -------------------------------------------------------------------------

extern "C" {

snk_word snk_int_from_i64(int64_t v) { return from_i64(v); }
snk_word snk_int_from_u64(uint64_t v) { return v <= static_cast<uint64_t>(small_max) ? from_small(static_cast<int64_t>(v)) : from_magnitude(1, v); }

snk_word snk_int_from_i128(int64_t hi, uint64_t lo)
{
    const bool negative = hi < 0;
    uint64_t h = static_cast<uint64_t>(hi), l = lo;
    if (negative) {   // the magnitude: the two's complement negated
        l = 0 - l;
        h = ~h + (l == 0 ? 1 : 0);
    }
    digit d[5];
    for (int i = 0; i < 5; ++i) {
        d[i] = static_cast<digit>(l & digit_mask);
        l = (l >> shift) | (h << (64 - shift));
        h >>= shift;
    }
    return make(negative ? -1 : 1, d, 5);
}

snk_int_result snk_int_from_digits(const char* text, size_t size, int base, bool negative)
{
    const bool binary = (base & (base - 1)) == 0;
    const int char_bits = bit_length_digit(static_cast<digit>(base)) - 1;   // of a binary base, a character's bits
    size_t width = 0;   // of another, as many characters as keep base**width below digit_base
    size_t room = 0;
    if (binary) {
        if (size > (SIZE_MAX - shift) / 8)
            snk_rt_out_of_memory();
        room = (size * static_cast<size_t>(char_bits) + shift - 1) / shift;
    } else {
        if (size > snk_int_max_str_digits)
            return failed(SNK_ERR_TOO_MANY_DIGITS);
        twodigits power = static_cast<twodigits>(base);
        while (power < digit_base) {
            power *= static_cast<twodigits>(base);
            ++width;
        }
        room = size / width + 1;
    }
    digit small[stack_digits];
    snk_big* cell = room > stack_digits ? new_cell(room) : nullptr;
    digit* z = cell != nullptr ? digits_of(cell) : small;
    const size_t n = binary ? digits_of_binary(z, text, size, char_bits) : digits_of_text(z, text, size, static_cast<twodigits>(base), width);
    return done(settle(cell, negative ? -1 : 1, z, n));
}

// (two's complement: a negative value's magnitude is its bytes inverted, plus one)
snk_int_result snk_int_from_bytes(const char* data, size_t size, bool little, bool is_signed)
{
    if (size > (SIZE_MAX - shift) / 8)
        snk_rt_out_of_memory();
    const bool negative = is_signed && size > 0 && low::load<uint8_t>(data, little ? size - 1 : 0) >= 0x80;
    const size_t room = (size * 8 + shift - 1) / shift;
    digit small[stack_digits];
    snk_big* cell = room > stack_digits ? new_cell(room) : nullptr;
    digit* z = cell != nullptr ? digits_of(cell) : small;
    size_t n = 0;
    twodigits accum = 0;
    int accumbits = 0;
    twodigits carry = negative ? 1 : 0;
    for (size_t i = 0; i < size; ++i) {
        twodigits part = low::load<uint8_t>(data, little ? i : size - 1 - i);
        if (negative) {
            part = (part ^ 0xFF) + carry;
            carry = part >> 8;
            part &= 0xFF;
        }
        accum |= part << accumbits;
        accumbits += 8;
        if (accumbits >= shift) {
            put(z, n, static_cast<digit>(accum & digit_mask));
            ++n;
            accum >>= shift;
            accumbits -= shift;
        }
    }
    if (accumbits != 0) {
        put(z, n, static_cast<digit>(accum));
        ++n;
    }
    return done(settle(cell, negative ? -1 : 1, z, n));
}

void snk_int_to_bytes(snk_word a, bool little, char* out, size_t size)
{
    const view v = view_of(a);
    const span m = view_span(v.d, v.small, v.n);
    const twodigits flip = v.sign < 0 ? 0xFF : 0;
    twodigits carry = v.sign < 0 ? 1 : 0;
    twodigits accum = 0;
    int accumbits = 0;
    size_t i = 0;
    for (size_t at = 0; at < size; ++at) {
        if (accumbits < 8 && i < m.n) {
            accum |= static_cast<twodigits>(get(m.d, i)) << accumbits;
            accumbits += shift;
            ++i;
        }
        const twodigits part = ((accum & 0xFF) ^ flip) + carry;
        carry = part >> 8;
        low::store<char>(out, little ? at : size - 1 - at, static_cast<char>(part & 0xFF));
        accum >>= 8;
        accumbits = accumbits > 8 ? accumbits - 8 : 0;
    }
}

snk_int_result snk_int_from_double(double x)
{
    if (is_nan(x))
        return failed(SNK_ERR_NAN);
    if (is_infinite(x))
        return failed(SNK_ERR_INFINITY);
    if (x > -4611686018427387904.0 && x < 4611686018427387904.0)   // |x| < 2**62
        return done(from_small(static_cast<int64_t>(x)));
    digit z[double_digits];
    const size_t n = digits_of_double(z, x);
    return done(make(x < 0 ? -1 : 1, z, n));
}

snk_int_i64 snk_int_to_i64(snk_word w) { return to_i64(w); }

snk_int_u64 snk_int_to_u64(snk_word w)
{
    const view v = view_of(w);
    const span m = view_span(v.d, v.small, v.n);
    snk_int_u64 r;
    r.fits = v.sign >= 0 && bit_length_mag(m) <= 64;
    r.value = r.fits ? low_u64(m) : 0;
    return r;
}

uint64_t snk_int_low_bits(snk_word w) { return low_bits(w); }
int snk_int_sign(snk_word w) { return word_sign(w); }

int64_t snk_int_bit_length(snk_word w)
{
    const view v = view_of(w);
    return bit_length_mag(view_span(v.d, v.small, v.n));
}

int64_t snk_int_bit_count(snk_word w)
{
    const view v = view_of(w);
    const span m = view_span(v.d, v.small, v.n);
    int64_t ones = 0;
    for (size_t i = 0; i < m.n; ++i)
        for (digit d = get(m.d, i); d != 0; d &= d - 1)
            ++ones;
    return ones;
}

snk_word snk_int_add(snk_word a, snk_word b)
{
    if (both_small(a, b))   // |a + b| < 2**63: no overflow
        return from_i64(small_value(a) + small_value(b));
    return add_words(a, b, 1);
}
snk_word snk_int_sub(snk_word a, snk_word b)
{
    if (both_small(a, b))
        return from_i64(small_value(a) - small_value(b));
    return add_words(a, b, -1);
}
snk_word snk_int_mul(snk_word a, snk_word b) { return mul_words(a, b, false); }
snk_word snk_int_add_into(snk_word a, snk_word b) { return is_big(a) ? add_words_into(a, b, 1) : snk_int_add(a, b); }
snk_word snk_int_sub_into(snk_word a, snk_word b) { return is_big(a) ? add_words_into(a, b, -1) : snk_int_sub(a, b); }
snk_word snk_int_mul_into(snk_word a, snk_word b) { return mul_words(a, b, true); }

// a | b in a's cell: a non-negative, b non-negative and no longer (the result a's length);
// otherwise as snk_int_or
snk_word snk_int_or_into(snk_word a, snk_word b)
{
    if (!is_big(a) || is_bool(b))
        return snk_int_or(a, b);
    snk_big* r = big_of(a);
    const view y = view_of(b);
    const span ym = view_span(y.d, y.small, y.n);
    if (r->size <= 0 || y.sign < 0 || ym.n > static_cast<size_t>(r->size) || !snk_rt_big_owned(r))
        return snk_int_or(a, b);
    digit* z = digits_of(r);
    for (size_t i = 0; i < ym.n; ++i)
        put(z, i, get(z, i) | get(ym.d, i));
    return a;
}

snk_word snk_int_copy(snk_word a)
{
    const view x = view_of(a);
    return make_span(x.sign, view_span(x.d, x.small, x.n));
}
snk_word snk_int_neg(snk_word a) { return negated(a); }
snk_word snk_int_abs(snk_word a)
{
    const view x = view_of(a);
    return make_span(1, view_span(x.d, x.small, x.n));
}
snk_word snk_int_invert(snk_word a)   // ~a is -a - 1
{
    if (is_small(a))
        return from_small(~small_value(a));
    return snk_int_sub(negated(a), from_small(1));
}

snk_word snk_int_and(snk_word a, snk_word b) { return bitwise(a, b, bit_op::and_); }
snk_word snk_int_or(snk_word a, snk_word b) { return bitwise(a, b, bit_op::or_); }
snk_word snk_int_xor(snk_word a, snk_word b) { return bitwise(a, b, bit_op::xor_); }

snk_word snk_int_gcd(snk_word a, snk_word b)
{
    const view x = view_of(a), y = view_of(b);
    mag ma = {nullptr, 0, 0}, mb = {nullptr, 0, 0}, mc = {nullptr, 0, 0}, md = {nullptr, 0, 0}, work = {nullptr, 0, 0};
    mag_set(&ma, view_span(x.d, x.small, x.n));
    mag_set(&mb, view_span(y.d, y.small, y.n));
    gcd_mag(&ma, &mb, &mc, &md, &work);
    const word g = make_span(1, mag_span(&ma));
    mag_free(&ma);
    mag_free(&mb);
    mag_free(&mc);
    mag_free(&md);
    mag_free(&work);
    return g;
}

snk_int_division snk_int_divmod(snk_word a, snk_word b) { return divide_words(a, b, true, true); }
snk_int_result snk_int_floordiv(snk_word a, snk_word b)
{
    const snk_int_division d = divide_words(a, b, true, false);
    return one_of(d.quo, d.status);
}
snk_int_result snk_int_mod(snk_word a, snk_word b)
{
    const snk_int_division d = divide_words(a, b, false, true);
    return one_of(d.rem, d.status);
}

snk_int_result snk_int_lshift(snk_word a, snk_word n)
{
    const shift_count c = count_of(n);
    if (c.status == SNK_ERR_NEGATIVE_SHIFT)
        return failed(c.status);
    const view x = view_of(a);
    if (x.sign == 0)
        return done(0);
    if (c.status != SNK_OK)
        return failed(c.status);
    const span m = view_span(x.d, x.small, x.n);
    const uint64_t digits = c.value / shift;
    if (digits >= static_cast<uint64_t>(1) << 38)
        return failed(SNK_ERR_MEMORY);
    if (m.n + digits > 3) {   // big: shifted straight into its cell
        if (digits >= max_digits - m.n - 1)
            snk_rt_out_of_memory();
        snk_big* r = new_cell(m.n + static_cast<size_t>(digits) + 1);
        set_size(r, x.sign, shl_digits(digits_of(r), m, c.value));
        return done(word_of(r));
    }
    digit z[4];
    const size_t used = shl_digits(z, m, c.value);
    return done(make(x.sign, z, used));
}

snk_int_result snk_int_rshift(snk_word a, snk_word n)
{
    const shift_count c = count_of(n);
    if (c.status == SNK_ERR_NEGATIVE_SHIFT)
        return failed(c.status);
    if (c.status != SNK_OK)   // every bit shifted out
        return done(from_small(word_sign(a) < 0 ? -1 : 0));
    if (is_small(a))
        return done(from_small(small_value(a) >> (c.value < 63 ? c.value : 63)));   // rounds toward minus infinity
    const view x = view_of(a);
    const span m = view_span(x.d, x.small, x.n);
    const size_t room = c.value / shift >= m.n ? 2 : m.n - static_cast<size_t>(c.value / shift) + 1;
    digit small[stack_digits];
    snk_big* cell = room > stack_digits ? new_cell(room) : nullptr;
    digit* z = cell != nullptr ? digits_of(cell) : small;
    const shifted s = shr_digits(z, m, c.value);
    const size_t used = x.sign < 0 && s.lost ? x_add(z, span_of(z, s.n), one()) : s.n;
    return done(settle(cell, x.sign, z, used));
}

snk_word snk_int_pow(snk_word a, snk_word n)
{
    const view x = view_of(a), e = view_of(n);
    if (e.sign == 0)
        return from_small(1);
    const span m = view_span(x.d, x.small, x.n);
    const bool odd = (get(view_span(e.d, e.small, e.n).d, 0) & 1) != 0;
    if (x.sign == 0 || (m.n == 1 && get(m.d, 0) == 1))   // 0 ** n, 1 ** n, (-1) ** n: any exponent
        return from_small(x.sign < 0 && !odd ? 1 : x.sign);
    const snk_int_i64 k = to_i64(n);
    // the result has about bit_length(a) * k bits: past what a cell holds, the heap runs out
    if (!k.fits || k.value > static_cast<int64_t>(max_digits) * shift / bit_length_mag(m))
        snk_rt_out_of_memory();
    mag base = {nullptr, 0, 0}, z = {nullptr, 0, 0}, t = {nullptr, 0, 0}, work = {nullptr, 0, 0};
    mag_set(&base, m);
    mag_set(&z, one());
    // right to left: z *= base for each set bit, base squared between
    uint64_t left = static_cast<uint64_t>(k.value);
    while (left != 0) {
        if ((left & 1) != 0) {
            mag_mul(&t, mag_span(&z), mag_span(&base), &work);
            mag_swap(&z, &t);
        }
        left >>= 1;
        if (left != 0) {
            mag_mul(&t, mag_span(&base), mag_span(&base), &work);
            mag_swap(&base, &t);
        }
    }
    const word w = make_span(x.sign < 0 && odd ? -1 : 1, mag_span(&z));
    mag_free(&base);
    mag_free(&z);
    mag_free(&t);
    mag_free(&work);
    return w;
}

snk_int_result snk_int_pow_mod(snk_word a, snk_word n, snk_word m)
{
    const view x = view_of(a), e = view_of(n), v = view_of(m);
    if (v.sign == 0)
        return failed(SNK_ERR_ZERO_MODULUS);
    const span xm = view_span(x.d, x.small, x.n), em = view_span(e.d, e.small, e.n), c = view_span(v.d, v.small, v.n);
    if (c.n == 1 && get(c.d, 0) == 1)
        return done(0);
    mag base = {nullptr, 0, 0}, z = {nullptr, 0, 0}, t = {nullptr, 0, 0}, work = {nullptr, 0, 0};
    snk_int_result r = failed(SNK_ERR_NOT_INVERTIBLE);
    bool ready = true;
    if (e.sign < 0) {
        ready = inverse(&base, x.sign, xm, c, &work);
    } else {   // a % |m|
        mag_rem(&base, xm, c, &work);
        if (x.sign < 0)
            mag_complement(&base, c, &t);
    }
    if (ready) {
        // left to right over the exponent's bits, reduced after each product
        mag_set(&z, one());
        for (int64_t i = bit_length_mag(em); i > 0; --i) {
            mag_mul(&t, mag_span(&z), mag_span(&z), &work);
            mag_rem(&z, mag_span(&t), c, &work);
            if (((get(em.d, static_cast<size_t>((i - 1) / shift)) >> ((i - 1) % shift)) & 1) != 0) {
                mag_mul(&t, mag_span(&z), mag_span(&base), &work);
                mag_rem(&z, mag_span(&t), c, &work);
            }
        }
        if (v.sign < 0)   // the modulus's sign: z - |m|
            mag_complement(&z, c, &t);
        r = done(make_span(v.sign, mag_span(&z)));
    }
    mag_free(&base);
    mag_free(&z);
    mag_free(&t);
    mag_free(&work);
    return r;
}

int snk_int_compare(snk_word a, snk_word b)
{
    if (!is_big(a) && !is_big(b)) {
        const int64_t x = value_of(a), y = value_of(b);
        return x < y ? -1 : x > y ? 1 : 0;
    }
    const view x = view_of(a), y = view_of(b);
    if (x.sign != y.sign)
        return x.sign < y.sign ? -1 : 1;
    const int c = cmp_mag(view_span(x.d, x.small, x.n), view_span(y.d, y.small, y.n));
    return x.sign < 0 ? -c : c;
}

int snk_int_compare_double(snk_word a, double x)
{
    if (is_nan(x))
        return 2;
    if (is_infinite(x))
        return x > 0 ? -1 : 1;
    const view v = view_of(a);
    const int xs = x < 0 ? -1 : x > 0 ? 1 : 0;
    if (v.sign != xs)   // (0.5 has a sign, and no digits)
        return v.sign < xs ? -1 : 1;
    if (v.sign == 0)
        return 0;
    // the same sign: compare magnitudes, the integer part first, then the fraction
    digit z[double_digits];
    const size_t n = digits_of_double(z, x);
    int c = cmp_mag(view_span(v.d, v.small, v.n), span_of(z, n));
    // a fraction: in the bits of a mantissa of 53, for |x| < 2**52 alone
    if (c == 0 && x > -4503599627370496.0 && x < 4503599627370496.0 && static_cast<double>(static_cast<int64_t>(x)) != x)
        c = -1;   // |a| is |x| without its fraction
    return v.sign < 0 ? -c : c;
}

int64_t snk_int_hash(snk_word a)
{
    constexpr int hash_bits = 61;
    constexpr uint64_t modulus = (static_cast<uint64_t>(1) << hash_bits) - 1;
    const view v = view_of(a);
    const span m = view_span(v.d, v.small, v.n);
    uint64_t x = 0;
    for (size_t i = m.n; i > 0; --i) {
        // x * 2**shift modulo 2**61 - 1 is a rotation of x's 61 bits
        x = ((x << shift) & modulus) | (x >> (hash_bits - shift));
        x += get(m.d, i - 1);
        if (x >= modulus)
            x -= modulus;
    }
    if (v.sign < 0)
        x = 0 - x;
    return x == UINT64_MAX ? -2 : static_cast<int64_t>(x);
}

snk_int_float snk_int_to_double(snk_word a)
{
    if (!is_big(a))
        return float_of(static_cast<double>(value_of(a)));   // correctly rounded
    const view v = view_of(a);
    const top_bits t = top_of(span_of(v.d, v.n));
    if (t.below > DBL_MAX_EXP - 64)
        return no_float(SNK_ERR_FLOAT_OVERFLOW);
    const double x = scale(static_cast<double>(t.bits), t.below);
    if (x == infinity())
        return no_float(SNK_ERR_FLOAT_OVERFLOW);
    return float_of(v.sign < 0 ? -x : x);
}

// long_true_divide
snk_int_float snk_int_truediv(snk_word aw, snk_word bw)
{
    const view x = view_of(aw), y = view_of(bw);
    if (y.sign == 0)
        return no_float(SNK_ERR_ZERO_DIVISION);
    const span a = view_span(x.d, x.small, x.n), b = view_span(y.d, y.small, y.n);
    const bool negate = (x.sign < 0) != (y.sign < 0);
    if (x.sign == 0)
        return float_of(negate ? -0.0 : 0.0);
    if (is_exact(a) && is_exact(b)) {   // one correctly rounded division
        const double r = double_of_digits(a) / double_of_digits(b);
        return float_of(negate ? -r : r);
    }
    const int64_t diff = bit_length_mag(a) - bit_length_mag(b);
    if (diff > DBL_MAX_EXP)
        return no_float(SNK_ERR_FLOAT_OVERFLOW);
    if (diff < DBL_MIN_EXP - DBL_MANT_DIG - 1)
        return float_of(negate ? -0.0 : 0.0);
    const int64_t e = (diff > DBL_MIN_EXP ? diff : DBL_MIN_EXP) - DBL_MANT_DIG - 2;
    // |a| * 2**-e, a digit or two longer than b at most (or a's own length), then by |b|
    const uint64_t up = e <= 0 ? static_cast<uint64_t>(-e) : 0, down = e <= 0 ? 0 : static_cast<uint64_t>(e);
    const size_t nx = e <= 0 ? a.n + static_cast<size_t>(up / shift) + 1 : down / shift >= a.n ? 1 : a.n - static_cast<size_t>(down / shift);
    digit small[4 * stack_digits];
    const size_t room = 2 * nx + 1 + b.n + divide_scratch(nx, b.n);
    digit* block = room > 4 * stack_digits ? scratch(room) : nullptr;
    digit* xs = block != nullptr ? block : small;
    digit* qs = onto(xs, nx);
    digit* rs = onto(qs, nx + 1);
    shifted s;
    if (e <= 0) {
        s.n = shl_digits(xs, a, up);
        s.lost = false;
    } else {
        s = shr_digits(xs, a, down);
    }
    const divided d = divrem_digits(qs, rs, span_of(xs, s.n), b, onto(rs, b.n));
    const snk_int_float r = rounded_quotient(qs, trim(qs, d.nq), e, s.lost || d.nr != 0, negate);
    low::release(block);
    return r;
}

// -- text --------------------------------------------------------------------------------

snk_status snk_int_decimal_begin(snk_int_decimal* d, snk_word a)
{
    const view v = view_of(a);
    const span m = view_span(v.d, v.small, v.n);
    d->length = 0;
    d->count = 0;
    d->parts = nullptr;
    d->negative = v.sign < 0;
    // the quick bound before the work: 10/3 > log2(10), so this many digits is too many
    constexpr size_t threshold = 640;   // _PY_LONG_MAX_STR_DIGITS_THRESHOLD
    if (m.n >= 10 * threshold / (3 * shift) + 2 && snk_int_max_str_digits / (3 * shift) <= (m.n - 11) / 10)
        return SNK_ERR_TOO_MANY_DIGITS;
    // base 10**9 digits (Knuth 4.4, method 1b)
    constexpr size_t per = (33 * decimal_shift) / (10 * shift - 33 * decimal_shift);
    const size_t room = 1 + m.n + m.n / per;
    if (room > sizeof d->small / sizeof(digit))
        d->parts = scratch(room);
    digit* parts = d->parts != nullptr ? d->parts : d->small;
    size_t size = 0;
    for (size_t i = m.n; i > 0; --i) {
        digit hi = get(m.d, i - 1);
        for (size_t j = 0; j < size; ++j) {
            const twodigits z = (static_cast<twodigits>(get(parts, j)) << shift) | hi;
            hi = static_cast<digit>(z / decimal_base);
            put(parts, j, static_cast<digit>(z - static_cast<twodigits>(hi) * decimal_base));
        }
        while (hi != 0) {
            put(parts, size, hi % decimal_base);
            ++size;
            hi /= decimal_base;
        }
    }
    if (size == 0) {
        put(parts, 0, 0);
        size = 1;
    }
    d->count = size;
    // the exact length
    size_t length = 1 + (size - 1) * decimal_shift;
    const digit top = get(parts, size - 1);
    for (digit tenpow = 10; top >= tenpow && tenpow < decimal_base; tenpow *= 10)
        ++length;
    if (length > snk_int_max_str_digits) {
        low::release(d->parts);
        return SNK_ERR_TOO_MANY_DIGITS;
    }
    d->length = length + (d->negative ? 1 : 0);
    return SNK_OK;
}

void snk_int_decimal_finish(snk_int_decimal* d, char* out)
{
    const digit* parts = d->parts != nullptr ? d->parts : d->small;
    const size_t first = d->negative ? 1 : 0;
    size_t at = d->length;
    for (size_t i = 0; i + 1 < d->count; ++i) {
        digit rem = get(parts, i);
        for (size_t j = 0; j < decimal_shift; ++j) {
            --at;
            low::store<char>(out, at, static_cast<char>('0' + rem % 10));
            rem /= 10;
        }
    }
    digit rem = get(parts, d->count - 1);
    while (at > first) {
        --at;
        low::store<char>(out, at, static_cast<char>('0' + rem % 10));
        rem /= 10;
    }
    if (d->negative)
        low::store<char>(out, 0, '-');
    low::release(d->parts);
}

size_t snk_int_base_length(snk_word a, int base, bool prefix)
{
    const int bits = base_bits(base);
    const int64_t used = snk_int_bit_length(a);
    return static_cast<size_t>(used == 0 ? 1 : (used + bits - 1) / bits) + (prefix ? 2 : 0) + (word_sign(a) < 0 ? 1 : 0);
}

// long_format_binary
void snk_int_base_write(snk_word a, int base, bool prefix, char* out)
{
    const view v = view_of(a);
    const span m = view_span(v.d, v.small, v.n);
    size_t first = 0;
    if (v.sign < 0) {
        low::store<char>(out, 0, '-');
        first = 1;
    }
    if (prefix) {
        low::store<char>(out, first, '0');
        low::store<char>(out, first + 1, base == 16 ? 'x' : base == 8 ? 'o' : 'b');
        first += 2;
    }
    const int bits = base_bits(base);
    const uint64_t mask = static_cast<uint64_t>(base - 1);
    size_t at = snk_int_base_length(a, base, prefix);
    twodigits accum = 0;
    int accumbits = 0;
    size_t i = 0;
    while (at > first) {
        if (accumbits < bits && i < m.n) {
            accum |= static_cast<twodigits>(get(m.d, i)) << accumbits;
            accumbits += shift;
            ++i;
        }
        --at;
        low::store<char>(out, at, hex_digits[accum & mask]);
        accum >>= bits;
        accumbits -= bits;
    }
}

}  // extern "C"

}  // namespace snakehead::core::bigint
