// SPDX-License-Identifier: MIT
// The runtime's core, decimal: a product in base 10**9 (snakehead/core/decimal.hpp). The digits are
// read into parts of nine and written from them in one pass each, so that a product costs what the
// multiplication does, and no conversion to base 2 and back.
//
// Mini-C++'s system profile (docs/design/mini-cpp.md): parts are read and written with get and put.
#include "snakehead/core/decimal.hpp"

#include "snakehead/low.hpp"

namespace snakehead::core::decimal {

using part = uint32_t;   // below 10**9

constexpr uint64_t base = 1000000000;
constexpr size_t width = 9;             // a part's digits
constexpr size_t karatsuba_cutoff = 48;   // parts of the shorter operand
constexpr size_t stack_parts = 96;      // operands and product of up to 32 parts between them need no block

SNK_FORCE_INLINE part get(const part* p, size_t i) { return low::load<part>(p, i); }
SNK_FORCE_INLINE void put(part* p, size_t i, part v) { low::store<part>(p, i, v); }
SNK_FORCE_INLINE const part* from(const part* p, size_t i) { return low::at(p, i * sizeof(part)); }
SNK_FORCE_INLINE part* onto(part* p, size_t i) { return low::at(p, i * sizeof(part)); }
SNK_FORCE_INLINE void zero(part* p, size_t n) { low::fill(p, 0, n * sizeof(part)); }

// The parts of a number, the least significant first
struct span {
    const part* p;
    size_t n;
};

SNK_FORCE_INLINE span span_of(const part* p, size_t n)
{
    span s;
    s.p = p;
    s.n = n;
    return s;
}

// a + b into z, a at least as long: how many parts it took (a.n, or one more)
static size_t add(part* z, span a, span b)
{
    uint32_t carry = 0;
    for (size_t i = 0; i < a.n; ++i) {
        const uint32_t v = get(a.p, i) + (i < b.n ? get(b.p, i) : 0) + carry;
        carry = v >= base ? 1 : 0;
        put(z, i, carry != 0 ? v - static_cast<uint32_t>(base) : v);
    }
    if (carry == 0)
        return a.n;
    put(z, a.n, 1);
    return a.n + 1;
}

// z += a, whose carry ends in z
static void add_into(part* z, span a)
{
    uint32_t carry = 0;
    for (size_t i = 0; i < a.n || carry != 0; ++i) {
        const uint32_t v = get(z, i) + (i < a.n ? get(a.p, i) : 0) + carry;
        carry = v >= base ? 1 : 0;
        put(z, i, carry != 0 ? v - static_cast<uint32_t>(base) : v);
    }
}

// z -= a, which is at most z
static void subtract_from(part* z, span a)
{
    uint32_t borrow = 0;
    for (size_t i = 0; i < a.n || borrow != 0; ++i) {
        const uint32_t taken = (i < a.n ? get(a.p, i) : 0) + borrow;
        const uint32_t v = get(z, i);
        borrow = v < taken ? 1 : 0;
        put(z, i, borrow != 0 ? v + static_cast<uint32_t>(base) - taken : v - taken);
    }
}

static size_t trim(const part* p, size_t n)
{
    while (n > 0 && get(p, n - 1) == 0)
        --n;
    return n;
}

// a * b into z (a.n + b.n parts, every one written), a no longer than b: each part of the product from
// the products that reach it. Sixteen of them and a rest fit 64 bits, so eight are added between two looks
// at the sum, and one division a part is enough.
static void multiply_school(part* z, span a, span b)
{
    if (a.n == 0) {
        zero(z, b.n);
        return;
    }
    constexpr uint64_t much = 8 * base * base;
    uint64_t carry = 0;
    for (size_t k = 0; k + 1 < a.n + b.n; ++k) {
        const size_t stop = k < a.n ? k + 1 : a.n;
        uint64_t sum = carry;   // (below a.n * 10**9 and a little)
        uint64_t over = 0;      // how often `much` was taken out
        size_t i = k < b.n ? 0 : k - b.n + 1;
        while (i < stop) {
            const size_t pause = stop - i < 8 ? stop : i + 8;
            for (; i < pause; ++i)
                sum += static_cast<uint64_t>(get(a.p, i)) * get(b.p, k - i);
            if (sum >= much) {
                sum -= much;
                ++over;
            }
        }
        const uint64_t up = sum / base;
        put(z, k, static_cast<part>(sum - up * base));
        carry = up + over * (much / base);
    }
    put(z, a.n + b.n - 1, static_cast<part>(carry));
}

static void multiply(part* z, span x, span y, part* w);

// a in slices of b as long as it is
static void multiply_lopsided(part* z, span a, span b, part* w)
{
    zero(z, a.n + b.n);
    size_t done = 0;
    while (done < b.n) {
        const size_t take = b.n - done < a.n ? b.n - done : a.n;
        multiply(w, a, span_of(from(b.p, done), take), onto(w, a.n + take));
        add_into(onto(z, done), span_of(w, trim(w, a.n + take)));
        done += take;
    }
}

// Karatsuba (Knuth 4.3.3): the products of the high halves and of the low ones side by side in z, then
// (ah + al) * (bh + bl) - ah * bh - al * bl added between them. b is the longer, and shorter than twice a.
static void multiply_halves(part* z, span a, span b, part* w)
{
    const size_t total = a.n + b.n, low_n = b.n >> 1, half = b.n - low_n + 1;
    const span al = span_of(a.p, low_n), ah = span_of(from(a.p, low_n), a.n - low_n);
    const span bl = span_of(b.p, low_n), bh = span_of(from(b.p, low_n), b.n - low_n);
    part* high = onto(z, 2 * low_n);
    multiply(z, al, bl, w);
    multiply(high, ah, bh, w);
    const size_t na = ah.n < al.n ? add(w, al, ah) : add(w, ah, al);
    part* w2 = onto(w, half);
    const size_t nb = add(w2, bh, bl);
    part* t = onto(w, 2 * half);
    multiply(t, span_of(w, na), span_of(w2, nb), onto(t, 2 * half));
    subtract_from(t, span_of(z, trim(z, 2 * low_n)));   // (each at most the product in t)
    subtract_from(t, span_of(high, trim(high, total - 2 * low_n)));
    add_into(onto(z, low_n), span_of(t, trim(t, na + nb)));
}

// x * y into z (x.n + y.n parts, none of them an operand's, every one written), with scratch parts w
static void multiply(part* z, span x, span y, part* w)
{
    const span a = x.n > y.n ? y : x, b = x.n > y.n ? x : y;
    if (a.n <= karatsuba_cutoff)
        multiply_school(z, a, b);
    else if (2 * a.n <= b.n)
        multiply_lopsided(z, a, b, w);
    else
        multiply_halves(z, a, b, w);
}

// The scratch parts multiply takes: with l the longer operand of a balanced product, a level takes
// 4 * (l / 2 + 2) and passes the rest down, 4 * l and 16 a level in all; a lopsided one, of a shorter
// operand s, 2 * s for a slice's product and then what a product of s parts takes.
static size_t scratch_parts(size_t s, size_t l)
{
    if (s <= karatsuba_cutoff)
        return 0;
    return (2 * s <= l ? 6 * s : 4 * l) + 1024;
}

static size_t parts_of(size_t digits) { return digits / width + (digits % width != 0 ? 1 : 0); }

// The n digits at t as parts
static void read(part* p, const char* t, size_t n)
{
    size_t i = 0;
    while (n > 0) {
        const size_t take = n < width ? n : width;
        part v = 0;
        for (size_t k = n - take; k < n; ++k)
            v = v * 10 + static_cast<part>(low::load<char>(t, k) - '0');
        put(p, i, v);
        ++i;
        n -= take;
    }
}

// The number as n digits (whatever lies above them is 0)
static void write(char* out, size_t n, const part* p)
{
    size_t i = 0;
    while (n > 0) {
        part v = get(p, i);
        ++i;
        for (size_t k = 0; k < width && n > 0; ++k) {
            --n;
            low::store<char>(out, n, static_cast<char>('0' + v % 10));
            v /= 10;
        }
    }
}

extern "C" {

void snk_decimal_product(const char* a, size_t na, const char* b, size_t nb, char* out)
{
    const size_t pa = parts_of(na), pb = parts_of(nb);
    const size_t held = 2 * (pa + pb);
    const size_t work = scratch_parts(pa < pb ? pa : pb, pa < pb ? pb : pa);
    if (pa > SIZE_MAX / 64 || pb > SIZE_MAX / 64)
        snk_rt_out_of_memory();
    part small[stack_parts];
    part* block = nullptr;
    if (held + work > stack_parts) {
        block = low::as<part>(low::acquire((held + work) * sizeof(part)));
        if (block == nullptr)
            snk_rt_out_of_memory();
    }
    part* x = block != nullptr ? block : small;
    part* y = onto(x, pa);
    part* z = onto(y, pb);
    read(x, a, na);
    read(y, b, nb);
    multiply(z, span_of(x, pa), span_of(y, pb), onto(z, pa + pb));
    write(out, na + nb, z);
    low::release(block);
}

}  // extern "C"

}  // namespace snakehead::core::decimal
