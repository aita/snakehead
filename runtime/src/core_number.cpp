// SPDX-License-Identifier: MIT AND PSF-2.0
// The runtime's core, the texts of numbers (snakehead/core/number.hpp).
//
// The rules of 'g' (when it goes over to an exponent) and of a spec without a type follow format_float_short
// in CPython 3.14's Python/pystrtod.c, and the grouping _PyUnicode_InsertThousandsGrouping in its
// Objects/unicodeobject.c. Copyright (c) 2001 Python Software Foundation; All Rights Reserved.
// Copyright (c) Corporation for National Research Initiatives. Used under the PSF License
// Agreement, with the rest of CPython's LICENSE (snakehead/runtime/LICENSE-CPYTHON).
//
// The conversions are written after these papers:
// - the shortest digits: Raffaello Giulietti, "The Schubfach way to render doubles" (2020);
// - a text's double: Daniel Lemire, "Number parsing at a gigabyte per second" (2021), and Noble Mushtak and
//   Daniel Lemire, "Fast number parsing without fallback" (2022): 19 digits and 128 bits of the power of
//   ten always decide. A longer text is compared with the exact digits of the middle of two doubles.
// - so many digits: the first 18 by one product with a power of ten, whose error is known; where that is
//   too close to a middle, or for more digits, the exact ones, 19 at a time.
//
// unicodeobject.c also carries this notice for the original string type, kept here as it
// keeps it:
/*
--------------------------------------------------------------------
The original string type implementation is:

  Copyright (c) 1999 by Secret Labs AB
  Copyright (c) 1999 by Fredrik Lundh

By obtaining, using, and/or copying this software and/or its
associated documentation, you agree that you have read, understood,
and will comply with the following terms and conditions:

Permission to use, copy, modify, and distribute this software and its
associated documentation for any purpose and without fee is hereby
granted, provided that the above copyright notice appears in all
copies, and that both that copyright notice and this permission notice
appear in supporting documentation, and that the name of Secret Labs
AB or the author not be used in advertising or publicity pertaining to
distribution of the software without specific, written prior
permission.

SECRET LABS AB AND THE AUTHOR DISCLAIMS ALL WARRANTIES WITH REGARD TO
THIS SOFTWARE, INCLUDING ALL IMPLIED WARRANTIES OF MERCHANTABILITY AND
FITNESS.  IN NO EVENT SHALL SECRET LABS AB OR THE AUTHOR BE LIABLE FOR
ANY SPECIAL, INDIRECT OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT
OF OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
--------------------------------------------------------------------
*/
#include "snakehead/core/number.hpp"
#include "snakehead/low.hpp"

namespace snakehead::core::number {

namespace low = snakehead::low;

static constexpr uint64_t top_bit = static_cast<uint64_t>(1) << 63;
static constexpr uint64_t hidden_bit = static_cast<uint64_t>(1) << 52;
static constexpr uint64_t ten_19 = 10000000000000000000u;
// The most digits exact_digits() writes: a middle of two doubles has 768, and the last step may add 38
static constexpr size_t exact_max = 820;

// -- writing ---------------------------------------------------------------------------------

static char digit_char(uint32_t d) { return static_cast<char>('0' + d); }

// The digits of 0 to 99
static const char pairs[201] = "00010203040506070809101112131415161718192021222324"
                               "25262728293031323334353637383940414243444546474849"
                               "50515253545556575859606162636465666768697071727374"
                               "75767778798081828384858687888990919293949596979899";

SNK_FORCE_INLINE void put_pair(char* out, size_t at, uint32_t v) { low::copy(low::at(out, at), &pairs[2 * v], 2); }

// The last n digits of v, zeros in front.
static void put_digits(char* out, uint64_t v, size_t n)
{
    uint64_t rest = v;
    size_t i = n;
    while (i >= 8) {   // eight at a time, in 32 bits
        const uint64_t q = rest / 100000000u;
        const uint32_t eight = static_cast<uint32_t>(rest - q * 100000000u);
        const uint32_t front = eight / 10000, back = eight - front * 10000;
        const uint32_t a = front / 100, c = back / 100;
        i -= 8;
        put_pair(out, i, a);
        put_pair(out, i + 2, front - a * 100);
        put_pair(out, i + 4, c);
        put_pair(out, i + 6, back - c * 100);
        rest = q;
    }
    uint32_t few = static_cast<uint32_t>(rest % 100000000u);
    while (i >= 2) {
        const uint32_t q = few / 100;
        i -= 2;
        put_pair(out, i, few - q * 100);
        few = q;
    }
    if (i > 0)
        low::store<char>(out, 0, digit_char(few % 10));
}

static size_t count_digits(uint64_t v)
{
    size_t n = 1;
    uint64_t rest = v;
    while (rest >= 10000) {
        rest /= 10000;
        n += 4;
    }
    return n + (rest >= 1000 ? 3 : rest >= 100 ? 2 : rest >= 10 ? 1 : 0);
}

// Each writes at byte `at` of out and returns where the next one goes.
static size_t put(char* out, size_t at, char c)
{
    low::store<char>(out, at, c);
    return at + 1;
}
static size_t put_zeros(char* out, size_t at, size_t n)
{
    low::fill(low::at(out, at), '0', n);
    return at + n;
}
static size_t put_text(char* out, size_t at, const char* t, size_t n)
{
    low::copy(low::at(out, at), t, n);
    return at + n;
}
static size_t put_exponent(char* out, size_t at, int exponent)
{
    const uint32_t e = static_cast<uint32_t>(exponent < 0 ? -exponent : exponent);
    size_t end = put(out, at, 'e');
    end = put(out, end, exponent < 0 ? '-' : '+');
    const size_t n = e >= 100 ? 3 : 2;
    put_digits(low::at(out, end), e, n);
    return end + n;
}

// -- doubles and powers of ten ---------------------------------------------------------------

// A positive finite double, or the middle of two: m * 2**e
struct binary {
    uint64_t m;
    int e;
};
static binary binary_of(double v)
{
    const uint64_t bits = low::bits_of(v);
    const uint64_t fraction = bits & (hidden_bit - 1);
    const int exponent = static_cast<int>((bits >> 52) & 0x7FF);
    binary b;
    b.m = exponent == 0 ? fraction : fraction | hidden_bit;
    b.e = (exponent == 0 ? 1 : exponent) - 1075;
    return b;
}
static bool is_finite(double v) { return ((low::bits_of(v) >> 52) & 0x7FF) != 0x7FF; }
static bool is_nan(double v) { return (low::bits_of(v) << 1) > (static_cast<uint64_t>(0x7FF) << 53); }
static double with_sign(double v, bool negative) { return low::double_of((low::bits_of(v) & ~top_bit) | (negative ? top_bit : 0)); }

// The largest e with 2**e <= 10**k, and the largest k with 10**k <= 2**e (the exponents used are below
// 1200, where both hold). A shift of a negative number rounds down.
static int log2_of_ten(int k) { return (k * 1741647) >> 19; }
static int log10_of_two(int e) { return static_cast<int>((static_cast<int64_t>(e) * 1262611) >> 22); }

// 10**k's first 128 bits, cut off: exact for k from 0 to 55. k is -342 to 325.
struct tens {
    uint64_t hi;
    uint64_t lo;
};
SNK_FORCE_INLINE tens power(int k)
{
    const uint32_t from_first = static_cast<uint32_t>(k + 351);
    const uint32_t kept = from_first / 27, rest = from_first % 27;
    const uint64_t five = snk_ten_five[rest];
    const low::Wide a = low::mul_wide(snk_ten_kept[2 * kept + 1], five), b = low::mul_wide(snk_ten_kept[2 * kept], five);
    const uint64_t mid = b.lo + a.hi;
    const uint64_t top = b.hi + (mid < b.lo ? 1 : 0);
    // the product of two numbers with their highest bits set: at most one zero in front
    const int up = (top & top_bit) != 0 ? 0 : 1;
    const uint32_t entry = static_cast<uint32_t>(k + 342);
    const uint64_t last = ((mid << up) | (up != 0 ? a.lo >> 63 : 0)), add = (snk_ten_short[entry / 16] >> (2 * (entry % 16))) & 3;
    tens t;
    t.lo = last + add;
    t.hi = ((top << up) | (up != 0 ? mid >> 63 : 0)) + (t.lo < last ? 1 : 0);
    return t;
}

// -- the shortest digits (Schubfach) ---------------------------------------------------------

// d * 10**e
struct decimal {
    uint64_t d;
    int e;
};

// g * c / 2**128, its lowest bit set where anything was cut off
static uint64_t round_to_odd(tens g, uint64_t c)
{
    const low::Wide x = low::mul_wide(g.lo, c), y = low::mul_wide(g.hi, c);
    const uint64_t mid = y.lo + x.hi;
    return (y.hi + (mid < y.lo ? 1 : 0)) | (mid > 1 ? 1 : 0);
}

static decimal shortest(double v)
{
    const binary b = binary_of(v);
    decimal r;
    if (b.e <= 0 && b.e > -53 && (b.m & ((static_cast<uint64_t>(1) << -b.e) - 1)) == 0) {   // an integer below 2**53
        r.d = b.m >> -b.e;
        r.e = 0;
        return r;
    }
    // what reads back as v lies between the middles to its two neighbours, and is a middle itself where v
    // is even; below a power of two the lower neighbour is half as far. All times four.
    const bool even = (b.m & 1) == 0;
    const bool closer = b.m == hidden_bit && b.e > -1074;
    const int k = static_cast<int>((static_cast<int64_t>(b.e) * 1262611 - (closer ? 524031 : 0)) >> 22);
    const int h = b.e + log2_of_ten(-k) + 1;
    tens g = power(-k);
    if (-k < 0 || -k > 55) {   // rounded up where it is not exact
        g.lo += 1;
        g.hi += g.lo == 0 ? 1 : 0;
    }
    const uint64_t middle = round_to_odd(g, (4 * b.m) << h);
    const uint64_t lower = round_to_odd(g, (4 * b.m - (closer ? 1 : 2)) << h) + (even ? 0 : 1);
    const uint64_t upper = round_to_odd(g, (4 * b.m + 2) << h) - (even ? 0 : 1);
    const uint64_t s = middle / 4;
    if (s >= 10) {   // one digit less: at most one such number is inside
        const uint64_t t = s / 10;
        const bool below = lower <= 40 * t, above = 40 * t + 40 <= upper;
        if (below != above) {
            r.d = t + (above ? 1 : 0);
            r.e = k + 1;
            return r;
        }
    }
    const bool below = lower <= 4 * s, above = 4 * s + 4 <= upper;
    const uint64_t half = 4 * s + 2;
    const bool up = below != above ? above : middle > half || (middle == half && (s & 1) != 0);
    r.d = s + (up ? 1 : 0);
    r.e = k;
    return r;
}

// -- so many digits --------------------------------------------------------------------------

// Digits, without zeros at their end: 0.d1d2...dn * 10**point; none for 0.
struct digits {
    size_t n;
    int64_t point;
};
static digits digits_of(size_t n, int64_t point)
{
    digits r;
    r.n = n;
    r.point = point;
    return r;
}

static size_t without_zeros(const char* d, size_t n)
{
    size_t left = n;
    while (left > 0 && low::load<char>(d, left - 1) == '0')
        left -= 1;
    return left;
}

// d * 10**e as digits
static digits digits_in(char* out, uint64_t d, int e)
{
    if (d == 0)
        return digits_of(0, 0);
    const size_t n = count_digits(d);
    put_digits(out, d, n);
    return digits_of(without_zeros(out, n), static_cast<int64_t>(n) + e);
}

static constexpr size_t whole_room = 17 * 19;   // (2**1024 has 309)

// hi:lo by 10**19, hi below it: Niels Moller and Torbjorn Granlund, "Improved division by invariant
// integers" (2011). `inverse` is (2**128 - 1) / 10**19 less 2**64.
struct divided_19 {
    uint64_t quo;
    uint64_t rem;
};
SNK_FORCE_INLINE divided_19 divide_19(uint64_t hi, uint64_t lo)
{
    const uint64_t inverse = 0xD83C94FB6D2AC34Au;
    const low::Wide p = low::mul_wide(inverse, hi);
    const uint64_t below = p.lo + lo;
    uint64_t q = p.hi + hi + (below < lo ? 1 : 0) + 1;
    uint64_t rem = lo - q * ten_19;
    if (rem > below) {
        q -= 1;
        rem += ten_19;
    }
    if (rem >= ten_19) {
        q += 1;
        rem -= ten_19;
    }
    divided_19 r;
    r.quo = q;
    r.rem = rem;
    return r;
}

// The first digits of b, exactly: all up to place `cut` (counted from the first digit, or with `places` from
// the point) and at least one more, or all there are. `more` is whether others follow.
struct exact {
    size_t n;
    int64_t point;
    bool more;
};
static exact exact_digits(char* out, binary b, int64_t cut, bool places)
{
    exact r;
    r.n = 0;
    r.point = 0;
    // the integer part and the fraction, each from its least 64 bits
    uint64_t whole[17];
    uint64_t part[18];
    size_t nwhole = 0, npart = 0;
    if (b.e >= 0) {
        const size_t at = static_cast<size_t>(b.e) / 64;
        const int bits = b.e % 64;
        for (size_t i = 0; i < at; ++i)
            whole[i] = 0;
        whole[at] = b.m << bits;
        whole[at + 1] = bits == 0 ? 0 : b.m >> (64 - bits);
        nwhole = at + (whole[at + 1] != 0 ? 2 : 1);
    } else {
        const int down = -b.e;
        if (down < 64) {
            whole[0] = b.m >> down;
            nwhole = whole[0] != 0 ? 1 : 0;
        }
        npart = (static_cast<size_t>(down) + 63) / 64;
        for (size_t i = 0; i < npart; ++i)
            part[i] = 0;
        // the lowest bit of m is the fraction's down-th
        const int up = static_cast<int>(npart * 64) - down;
        part[0] = b.m << up;
        if (npart > 1 && up != 0)
            part[1] = b.m >> (64 - up);
    }
    // the integer part, nineteen digits at a time from the last, at the end of the room for them
    size_t at = whole_room;
    while (nwhole > 0) {
        uint64_t rest = 0;
        for (size_t i = nwhole; i > 0; --i) {
            const divided_19 d = divide_19(rest, whole[i - 1]);
            whole[i - 1] = d.quo;
            rest = d.rem;
        }
        if (whole[nwhole - 1] == 0)
            nwhole -= 1;
        at -= 19;
        put_digits(low::at(out, at), rest, 19);
    }
    while (at < whole_room && low::load<char>(out, at) == '0')
        at += 1;
    r.n = whole_room - at;
    r.point = static_cast<int64_t>(r.n);
    low::move(out, low::at(out, at), r.n);
    // the fraction, nineteen at a time: what a product with 10**19 carries out of it
    size_t first = 0;
    while (first < npart && part[first] == 0)
        first += 1;
    while (first < npart) {
        const int64_t last = places ? r.point + cut : cut;
        if (last < 0 || (r.n > 0 && static_cast<int64_t>(r.n) > last))
            break;
        uint64_t carry = 0;
        for (size_t i = first; i < npart; ++i) {
            const low::Wide w = low::mul_wide(part[i], ten_19);
            part[i] = w.lo + carry;
            carry = w.hi + (part[i] < carry ? 1 : 0);
        }
        while (first < npart && part[first] == 0)
            first += 1;
        if (r.n == 0) {   // zeros in front only move the point
            const size_t n = carry == 0 ? 0 : count_digits(carry);
            put_digits(out, carry, n);
            r.n = n;
            r.point -= 19 - static_cast<int64_t>(n);
        } else {
            put_digits(low::at(out, r.n), carry, 19);
            r.n += 19;
        }
    }
    r.more = first < npart;
    return r;
}

// b * 10**k (below 10**19) rounded to an integer, to even between two; where it is not below `limit`, to a
// multiple of ten, of which d is the tenth. sure: whether the product says which way.
struct product {
    uint64_t d;
    bool tenth;
    bool sure;
};
static product rounded_product(binary b, int k, uint64_t limit)
{
    product r;
    r.d = 0;
    r.tenth = false;
    r.sure = false;
    const tens g = power(k);
    const int up = low::count_zeros(b.m);
    const uint64_t m = b.m << up;
    const low::Wide x = low::mul_wide(g.lo, m), y = low::mul_wide(g.hi, m);
    const uint64_t mid = y.lo + x.hi, hi = y.hi + (mid < y.lo ? 1 : 0);
    // the value is hi:mid:lo * 2**(e + 192) with its unit at hi's lowest bit where down is 0
    const int down = -(b.e - up + log2_of_ten(k) - 127) - 128;
    if (down < 0)
        return r;
    // the integer, and the first 64 bits of the fraction: the power's error and what is cut off add less
    // than two to them, and nothing where `whole`
    uint64_t d = 0, f = 0;
    bool whole = k >= 0 && k <= 55 && x.lo == 0;
    if (down == 0) {
        d = hi;
        f = mid;
    } else if (down < 64) {
        d = hi >> down;
        f = hi << (64 - down) | mid >> down;
        whole = whole && mid << (64 - down) == 0;
    } else if (down < 128) {
        f = hi >> (down - 64);
        whole = whole && down == 64 && mid == 0;
    } else {
        whole = false;
    }
    if (d < limit) {
        if (f == top_bit && whole)
            r.d = d + (d & 1);
        else if (f > top_bit || f < top_bit - 2)
            r.d = d + (f > top_bit ? 1 : 0);
        else
            return r;
        r.sure = true;
        return r;
    }
    r.tenth = true;
    const uint64_t tenth = d / 10, last = d - 10 * tenth;
    if (last == 5 && f == 0) {
        if (!whole)
            return r;
        r.d = tenth + (tenth & 1);
    } else if (last == 4 && f >= ~static_cast<uint64_t>(1)) {
        return r;
    } else {
        r.d = tenth + (last >= 5 ? 1 : 0);
    }
    r.sure = true;
    return r;
}

static uint64_t ten_to(int64_t n)
{
    uint64_t p = 1;
    for (int64_t i = 0; i < n; ++i)
        p *= 10;
    return p;
}

// v rounded by one product, to `cut` digits or places: not sure where that cannot say, or takes more than
// 18 digits. d * 10**e.
struct quick {
    decimal value;
    bool sure;
};
static quick rounded_quickly(binary b, int64_t cut, bool places)
{
    quick r;
    r.value.d = 0;
    r.value.e = 0;
    r.sure = false;
    // v is at least 10**low, and below 10**(low + 2)
    const int low = log10_of_two(b.e + 63 - low::count_zeros(b.m));
    if (places ? cut + low > 16 || cut < -300 || cut > 325 : cut > 17 || cut - 1 - low > 325)
        return r;
    int64_t k = cut;
    uint64_t limit = ~static_cast<uint64_t>(0);
    if (!places) {
        k = cut - 1 - low;
        limit = ten_to(cut);
    }
    const product p = rounded_product(b, static_cast<int>(k), limit);
    r.value.d = p.d;
    r.value.e = static_cast<int>(-k) + (p.tenth ? 1 : 0);
    r.sure = p.sure;
    return r;
}

// v's digits rounded to `cut` of them, or with `places` to so many after the point (`cut` may be negative),
// to even between two, into out (exact_max bytes).
static digits rounded(char* out, double v, int64_t cut, bool places)
{
    const binary b = binary_of(v);
    if (b.m == 0)
        return digits_of(0, 0);
    const quick q = rounded_quickly(b, cut, places);
    if (q.sure)
        return digits_in(out, q.value.d, q.value.e);
    const exact x = exact_digits(out, b, cut, places);
    const int64_t end = places ? x.point + cut : cut;
    if (end < 0)
        return digits_of(0, 0);
    if (static_cast<int64_t>(x.n) <= end)
        return digits_of(without_zeros(out, x.n), x.point);
    const size_t n = static_cast<size_t>(end);
    const char next = low::load<char>(out, n);
    bool up = next > '5';
    if (next == '5') {
        const bool odd = n > 0 && ((low::load<char>(out, n - 1) - '0') & 1) != 0;
        up = odd || x.more || without_zeros(low::at(out, n + 1), x.n - n - 1) != 0;
    }
    if (!up) {
        const size_t left = without_zeros(out, n);
        return digits_of(left, left == 0 ? 0 : x.point);
    }
    size_t left = n;   // nines at the end become zeros
    while (left > 0 && low::load<char>(out, left - 1) == '9')
        left -= 1;
    if (left == 0) {
        low::store<char>(out, 0, '1');
        return digits_of(1, x.point + 1);
    }
    low::store<char>(out, left - 1, static_cast<char>(low::load<char>(out, left - 1) + 1));
    return digits_of(left, x.point);
}

// -- a double from digits --------------------------------------------------------------------

// The bits of the double nearest to w * 10**q, to even between two; w is not 0
static uint64_t nearest_bits(uint64_t w, int64_t q)
{
    static_assert(sizeof(double) == 8);
    const uint64_t infinity = static_cast<uint64_t>(0x7FF) << 52;
    if (q < -342)
        return 0;
    if (q > 308)
        return infinity;
    const int k = static_cast<int>(q);
    tens g = power(k);
    if (k < 0) {   // the paper's table rounds these up
        g.lo += 1;
        g.hi += g.lo == 0 ? 1 : 0;
    }
    const int up = low::count_zeros(w);
    const uint64_t m = w << up;
    const low::Wide y = low::mul_wide(g.hi, m);
    uint64_t hi = y.hi, lo = y.lo;
    if ((hi & 0x1FF) == 0x1FF) {   // the lower half may reach the bits that decide
        lo += low::mul_wide(g.lo, m).hi;
        hi += lo < y.lo ? 1 : 0;
    }
    const int top = static_cast<int>(hi >> 63);
    uint64_t mantissa = hi >> (top + 9);   // 54 bits: one more than a double's
    int exponent = log2_of_ten(k) + 63 + top - up + 1023;
    if (exponent <= 0) {   // subnormal, perhaps
        const int down = 1 - exponent;
        if (down >= 64)
            return 0;
        mantissa >>= down;
        mantissa = (mantissa + (mantissa & 1)) >> 1;
        return mantissa;   // (rounded up to 2**52 it is the smallest normal one)
    }
    // a middle exactly: only where 5**|q| divides out, which rounds to even
    if (lo <= 1 && k >= -4 && k <= 23 && (mantissa & 3) == 1 && mantissa << (top + 9) == hi)
        mantissa -= 1;
    mantissa = (mantissa + (mantissa & 1)) >> 1;
    if (mantissa >= 2 * hidden_bit) {
        mantissa = hidden_bit;
        exponent += 1;
    }
    if (exponent >= 0x7FF)
        return infinity;
    return static_cast<uint64_t>(exponent) << 52 | (mantissa & (hidden_bit - 1));
}

// The double nearest to the n digits at d (the first is not 0): 0.d1d2...dn * 10**point
static double nearest(const char* d, size_t n, int64_t point)
{
    if (n == 0)
        return 0.0;
    const size_t first = n < 19 ? n : 19;
    uint64_t w = 0;
    for (size_t i = 0; i < first; ++i)
        w = w * 10 + static_cast<uint64_t>(low::load<char>(d, i) - '0');
    const int64_t q = point - static_cast<int64_t>(first);
    const uint64_t below = nearest_bits(w, q);
    if (n <= 19)
        return low::double_of(below);
    const uint64_t above = nearest_bits(w + 1, q);
    if (below == above)
        return low::double_of(below);
    // the two are neighbours: against the exact digits of their middle
    binary b = binary_of(low::double_of(below));
    b.m = 2 * b.m + 1;
    b.e -= 1;
    char middle[exact_max];
    const exact x = exact_digits(middle, b, static_cast<int64_t>(exact_max), false);
    const size_t nx = without_zeros(middle, x.n);
    int order = point < x.point ? -1 : point > x.point ? 1 : 0;
    for (size_t i = 0; i < n && i < nx && order == 0; ++i)
        order = static_cast<int>(low::load<char>(d, i)) - static_cast<int>(low::load<char>(middle, i));
    if (order == 0 && n != nx)   // (no zeros at the end of either)
        order = n < nx ? -1 : 1;
    if (order == 0)
        order = (below & 1) != 0 ? 1 : -1;
    return low::double_of(order < 0 ? below : above);
}

// -- layouts ---------------------------------------------------------------------------------

// d's digits from `from` on in n places, zeros where it has none
static size_t put_places(char* out, size_t at, const char* d, size_t nd, size_t from, size_t n)
{
    const size_t given = from >= nd ? 0 : nd - from < n ? nd - from : n;
    const size_t end = put_text(out, at, low::at(d, given == 0 ? 0 : from), given);
    return put_zeros(out, end, n - given);
}

// Digits with a point among them, or zeros up to it, and `places` after it
static size_t put_fixed(char* out, size_t at, const char* d, digits r, size_t places, bool point)
{
    size_t end = at;
    if (r.n == 0 || r.point <= 0)
        end = put(out, end, '0');
    else
        end = put_places(out, end, d, r.n, 0, static_cast<size_t>(r.point));
    if (places > 0 || point)
        end = put(out, end, '.');
    if (places == 0)
        return end;
    size_t zeros = 0, from = 0;
    if (r.n > 0 && r.point > 0)
        from = static_cast<size_t>(r.point);
    if (r.n > 0 && r.point < 0)
        zeros = static_cast<uint64_t>(-r.point) < places ? static_cast<size_t>(-r.point) : places;
    end = put_zeros(out, end, zeros);
    return put_places(out, end, d, r.n, from, places - zeros);
}

// One digit, `places` more and an exponent
static size_t put_scientific(char* out, size_t at, const char* d, digits r, size_t places, bool point)
{
    size_t end = put_places(out, at, d, r.n, 0, 1);
    if (places > 0 || point)
        end = put(out, end, '.');
    end = put_places(out, end, d, r.n, 1, places);
    return put_exponent(out, end, r.n == 0 ? 0 : static_cast<int>(r.point) - 1);
}

// repr()'s text of a finite v that is not negative: `point` a point in every form
static size_t put_repr(char* out, size_t at, double v, bool point)
{
    char d[snk_int_text_max];
    digits r = digits_of(0, 0);
    if (low::bits_of(v) != 0) {
        const decimal s = shortest(v);
        r = digits_in(d, s.d, s.e);
    }
    if (r.point > -4 && r.point <= 16) {
        const int64_t places = static_cast<int64_t>(r.n) - r.point;
        return put_fixed(out, at, d, r, places > 0 ? static_cast<size_t>(places) : 1, true);
    }
    return put_scientific(out, at, d, r, r.n - 1, point);
}

// 'g', p digits at most; without a type a point follows one digit less, and is always there
static size_t put_general(char* out, double v, int64_t p, bool alt, bool typed)
{
    char d[exact_max];
    const digits r = rounded(d, v, p, false);
    const int64_t point = r.n == 0 ? 1 : r.point;
    const int64_t shown = alt ? p : r.n == 0 ? 1 : static_cast<int64_t>(r.n);   // (zeros at the end only with #)
    if (point <= -4 || point > (typed ? p : p - 1))
        return put_scientific(out, 0, d, r, static_cast<size_t>(shown - 1), alt);
    const size_t places = shown > point ? static_cast<size_t>(shown - point) : 0;
    const bool whole = places == 0 && !alt && !typed;
    return put_fixed(out, 0, d, r, whole ? 1 : places, alt);
}

// -- a spec ----------------------------------------------------------------------------------

static bool is_align(char c) { return c == '<' || c == '>' || c == '=' || c == '^'; }

// The digits at `at` as a number: SNK_ERR_RANGE past 64 bits
struct counted {
    int64_t value;
    size_t next;
    snk_status status;
};
static counted read_count(const char* t, size_t n, size_t at)
{
    counted r;
    r.value = 0;
    r.next = at;
    r.status = SNK_OK;
    while (r.next < n && snk_ascii_is_digit(low::load<char>(t, r.next))) {
        const int64_t d = low::load<char>(t, r.next) - '0';
        if (r.value > (INT64_MAX - d) / 10) {
            r.status = SNK_ERR_RANGE;
            return r;
        }
        r.value = r.value * 10 + d;
        r.next += 1;
    }
    return r;
}

// Whether c is the byte at `at`
static bool is_at(const char* t, size_t n, size_t at, char c) { return at < n && low::load<char>(t, at) == c; }

}  // namespace snakehead::core::number

using namespace snakehead::core::number;

extern "C" {

size_t snk_u64_text(char* out, uint64_t v)
{
    const size_t n = count_digits(v);
    put_digits(out, v, n);
    return n;
}

size_t snk_i64_text(char* out, int64_t v)
{
    if (v >= 0)
        return snk_u64_text(out, static_cast<uint64_t>(v));
    low::store<char>(out, 0, '-');
    return 1 + snk_u64_text(low::at(out, 1), 0 - static_cast<uint64_t>(v));
}

size_t snk_float_repr(char* out, double v)
{
    if (is_nan(v))
        return put_text(out, 0, "nan", 3);
    const bool negative = (low::bits_of(v) & top_bit) != 0;
    const size_t at = negative ? put(out, 0, '-') : 0;
    if (!is_finite(v))
        return put_text(out, at, "inf", 3);
    return put_repr(out, at, with_sign(v, false), false);
}

size_t snk_float_text_room(double v, snk_float_form form)
{
    // the digits before the point, those after it, the point, the zeros of 'g' (three) and an exponent
    const binary b = binary_of(v);
    const int before = form.type == 'f' && b.m != 0 && b.e + 64 > 0 ? log10_of_two(b.e + 64) + 2 : 1;
    const size_t after = form.precision > 0 ? static_cast<size_t>(form.precision) : 0;
    return static_cast<size_t>(before) + after + snk_float_repr_max;
}

size_t snk_float_text(char* out, double v, snk_float_form form)
{
    if (form.type == 'f') {
        char d[exact_max];
        const digits r = rounded(d, v, form.precision, true);
        return put_fixed(out, 0, d, r, static_cast<size_t>(form.precision), form.alt);
    }
    if (form.type == 'e') {
        char d[exact_max];
        const digits r = rounded(d, v, static_cast<int64_t>(form.precision) + 1, false);
        return put_scientific(out, 0, d, r, static_cast<size_t>(form.precision), form.alt);
    }
    if (form.type == 0 && form.precision < 0)
        return put_repr(out, 0, v, form.alt);
    return put_general(out, v, form.precision == 0 ? 1 : form.precision, form.alt, form.type != 0);
}

snk_parsed_float snk_text_parse_float(const char* t, size_t n)
{
    snk_parsed_float r;
    r.value = 0.0;
    r.status = SNK_ERR_SYNTAX;
    const snk_range s = snk_text_strip_number(t, n);
    size_t at = s.begin;
    const bool negative = is_at(t, s.end, at, '-');
    if (negative || is_at(t, s.end, at, '+'))
        at += 1;
    // digits, with single underscores between two and a point among them: the first nineteen that count
    uint64_t w = 0;
    size_t taken = 0;        // the digits in w
    int64_t point = 0;       // w's point, from its last digit on
    bool longer = false;     // whether one that is not 0 was left out
    bool pointed = false, any = false, after_digit = false;
    const size_t start = at;
    while (at < s.end) {
        const char c = low::load<char>(t, at);
        if (snk_ascii_is_digit(c)) {
            if (taken < 19) {
                w = w * 10 + static_cast<uint64_t>(c - '0');
                taken += w != 0 ? 1 : 0;
                point -= pointed ? 1 : 0;
            } else {
                longer = longer || c != '0';
                point += pointed ? 0 : 1;
            }
            any = true;
            after_digit = true;
        } else if (c == '_') {
            if (!after_digit || at + 1 >= s.end || !snk_ascii_is_digit(low::load<char>(t, at + 1)))
                return r;
            after_digit = false;
        } else if (c == '.' && !pointed) {
            pointed = true;
            after_digit = false;
        } else {
            break;
        }
        at += 1;
    }
    const size_t end = at;
    if (!any) {
        const size_t left = s.end - start;
        char word[8];
        if (pointed || left > sizeof word)
            return r;
        snk_bytes_lower(word, low::at(t, start), left);
        if ((left == 3 && low::equal(word, "inf", 3)) || (left == 8 && low::equal(word, "infinity", 8)))
            r.value = with_sign(low::double_of(static_cast<uint64_t>(0x7FF) << 52), negative);
        else if (left == 3 && low::equal(word, "nan", 3))
            r.value = with_sign(low::double_of(static_cast<uint64_t>(0xFFF) << 51), negative);
        else
            return r;
        r.status = SNK_OK;
        return r;
    }
    int64_t exponent = 0;
    if (at < s.end) {
        if (low::load<char>(t, at) != 'e' && low::load<char>(t, at) != 'E')
            return r;
        at += 1;
        const bool down = is_at(t, s.end, at, '-');
        if (down || is_at(t, s.end, at, '+'))
            at += 1;
        after_digit = false;
        while (at < s.end) {
            const char c = low::load<char>(t, at);
            if (snk_ascii_is_digit(c)) {
                if (exponent < (static_cast<int64_t>(1) << 58))   // (far past what any text's digits make up for)
                    exponent = exponent * 10 + (c - '0');
                after_digit = true;
            } else if (c == '_' && after_digit) {
                after_digit = false;
            } else {
                return r;
            }
            at += 1;
        }
        if (!after_digit)
            return r;
        exponent = down ? -exponent : exponent;
    }
    r.status = SNK_OK;
    double v = 0.0;
    if (w != 0 && !longer) {
        v = low::double_of(nearest_bits(w, point + exponent));
    } else if (w != 0) {
        // all the digits that can matter: past those of a middle, only whether there are others
        char d[exact_max];
        size_t nd = 0;
        bool others = false;
        for (size_t i = start; i < end; ++i) {
            const char c = low::load<char>(t, i);
            if (!snk_ascii_is_digit(c) || (nd == 0 && c == '0'))
                continue;
            if (nd < exact_max - 1) {
                low::store<char>(d, nd, c);
                nd += 1;
            } else {
                others = others || c != '0';
            }
        }
        if (others) {
            low::store<char>(d, nd, '1');
            nd += 1;
        }
        v = nearest(d, without_zeros(d, nd), point + 19 + exponent);
    }
    r.value = with_sign(v, negative);
    return r;
}

double snk_float_round(double v, int64_t places)
{
    const bool negative = (low::bits_of(v) & top_bit) != 0;
    const binary b = binary_of(with_sign(v, false));
    // CPython's limits: past them the answer is v, or a zero
    if (b.m == 0 || places > 323)
        return v;
    if (places < -308)
        return with_sign(0.0, negative);
    const quick q = rounded_quickly(b, places, true);
    if (q.sure)
        return with_sign(q.value.d == 0 ? 0.0 : low::double_of(nearest_bits(q.value.d, q.value.e)), negative);
    char d[exact_max];
    const digits r = rounded(d, with_sign(v, false), places, true);
    return with_sign(nearest(d, r.n, r.point), negative);
}

snk_spec snk_spec_read(const char* t, size_t n, char aligned)
{
    snk_spec p;
    p.width = -1;
    p.precision = -1;
    p.fill_size = 0;
    p.fill = ' ';
    p.align = 0;
    p.sign = '-';
    p.group = 0;
    p.type = 0;
    p.no_neg_0 = false;
    p.alt = false;
    p.status = SNK_OK;
    size_t at = 0;
    if (n > 0) {
        const size_t after = snk_utf8_decode(t, n, 0).next;   // the fill may be any character
        if (after < n && is_align(low::load<char>(t, after))) {
            p.fill_size = static_cast<uint32_t>(after);
            p.align = low::load<char>(t, after);
            at = after + 1;
        } else if (is_align(low::load<char>(t, 0))) {
            p.align = low::load<char>(t, 0);
            at = 1;
        }
    }
    if (is_at(t, n, at, '+') || is_at(t, n, at, '-') || is_at(t, n, at, ' ')) {
        p.sign = low::load<char>(t, at);
        at += 1;
    }
    if (is_at(t, n, at, 'z')) {
        p.no_neg_0 = true;
        at += 1;
    }
    if (is_at(t, n, at, '#')) {
        p.alt = true;
        at += 1;
    }
    // 0 before the width: zeros as the fill unless one is given, after the sign unless an alignment is
    // given or the type's own is a str's (CPython 3.10 on: '010' left-aligns a str)
    if (is_at(t, n, at, '0')) {
        if (p.fill_size == 0)
            p.fill = '0';
        if (p.align == 0 && aligned == '>')
            p.align = '=';
        at += 1;
    }
    if (at < n && snk_ascii_is_digit(low::load<char>(t, at))) {
        const counted width = read_count(t, n, at);
        p.width = width.value;
        p.status = width.status;
        at = width.next;
    }
    if (is_at(t, n, at, ',') || is_at(t, n, at, '_')) {
        p.group = low::load<char>(t, at);
        at += 1;
    }
    if (is_at(t, n, at, '.')) {
        const counted precision = read_count(t, n, at + 1);
        p.precision = precision.value;
        p.status = p.status == SNK_OK ? precision.status : p.status;
        at = precision.next;
    }
    if (at < n)
        p.type = low::load<char>(t, at);
    if (p.align == 0)
        p.align = aligned;
    return p;
}

void snk_group(char* out, const char* t, int64_t n, char separator, int64_t every, int64_t digits)
{
    size_t at = 0;
    for (int64_t left = digits; left > 0; --left) {   // the digits still to write
        low::store<char>(out, at, left > n ? '0' : low::load<char>(t, static_cast<size_t>(n - left)));
        at += 1;
        if (left > 1 && (left - 1) % every == 0) {
            low::store<char>(out, at, separator);
            at += 1;
        }
    }
}

}  // extern "C"
