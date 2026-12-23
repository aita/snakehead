// SPDX-License-Identifier: MIT
// The runtime's own: a float's decimal digits, for text.cpp, str.cpp and builtins.cpp.
//
// Hosted builds take std::to_chars. libstdc++'s brings 120 KB of tables, whatever a program prints,
// so with SNAKEHEAD_MCU the digits come from small_float below: exact arithmetic on integers of
// up to 1,280 bits, no table, no allocation, some 700 bytes of stack. Its text is std::to_chars's,
// byte for byte (tests/runtime/float_text.cpp compares them); it is slower.
#ifndef SNAKEHEAD_FLOAT_TEXT_HPP
#define SNAKEHEAD_FLOAT_TEXT_HPP

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <bit>
#include <charconv>
#include <cstdint>
#include <cstring>
#endif

namespace snakehead::small_float {

// A natural number, its words from the lowest; n is 0 for zero, and the top word is not 0.
struct Nat {
    static constexpr int room = 40;
    std::uint32_t w[room];
    int n = 0;

    void set(std::uint64_t v)
    {
        n = 0;
        for (; v != 0; v >>= 32)
            w[n++] = static_cast<std::uint32_t>(v);
    }
    void copy(const Nat& o)
    {
        n = o.n;
        std::memcpy(w, o.w, static_cast<std::size_t>(n) * sizeof w[0]);
    }
    void times(std::uint32_t k)
    {
        std::uint32_t carry = 0;
        for (int i = 0; i < n; i++) {
            const std::uint64_t p = std::uint64_t{w[i]} * k + carry;
            w[i] = static_cast<std::uint32_t>(p);
            carry = static_cast<std::uint32_t>(p >> 32);
        }
        if (carry != 0)
            w[n++] = carry;
    }
    void times_power_of_5(int e)
    {
        for (; e >= 13; e -= 13)
            times(1220703125u);   // 5**13, the largest in a word
        std::uint32_t k = 1;
        for (; e > 0; e--)
            k *= 5;
        times(k);
    }
    void shift_left(int bits)
    {
        if (n == 0 || bits == 0)
            return;
        const int words = bits / 32, rest = bits % 32;
        const std::uint32_t top = rest != 0 ? w[n - 1] >> (32 - rest) : 0;
        for (int i = n - 1; i >= 0; i--)
            w[i + words] = rest != 0 ? w[i] << rest | (i > 0 ? w[i - 1] >> (32 - rest) : 0) : w[i];
        std::memset(w, 0, static_cast<std::size_t>(words) * sizeof w[0]);
        n += words;
        if (top != 0)
            w[n++] = top;
    }
    void add(const Nat& o)
    {
        std::uint64_t carry = 0;
        for (int i = 0; i < o.n || (carry != 0 && i < n); i++) {
            if (i == n)
                w[n++] = 0;
            carry += std::uint64_t{w[i]} + (i < o.n ? o.w[i] : 0);
            w[i] = static_cast<std::uint32_t>(carry);
            carry >>= 32;
        }
        if (carry != 0)
            w[n++] = static_cast<std::uint32_t>(carry);
    }
    // less by o, which is no larger
    void subtract(const Nat& o)
    {
        std::uint32_t borrow = 0;
        for (int i = 0; i < n && (i < o.n || borrow != 0); i++) {
            const std::uint64_t d = std::uint64_t{w[i]} - (i < o.n ? o.w[i] : 0) - borrow;
            w[i] = static_cast<std::uint32_t>(d);
            borrow = static_cast<std::uint32_t>(d >> 32) & 1u;
        }
        while (n > 0 && w[n - 1] == 0)
            n--;
    }
    // below 0, 0 or above 0 as this is below, equal to or above o
    int compare(const Nat& o) const
    {
        if (n != o.n)
            return n < o.n ? -1 : 1;
        for (int i = n - 1; i >= 0; i--)
            if (w[i] != o.w[i])
                return w[i] < o.w[i] ? -1 : 1;
        return 0;
    }
};

// v = r / s * 10**k with 1 <= r / s < 10, for a finite v > 0; half_ulp, over the same s, is half the
// distance to the next float below (that above is twice as far where `uneven`).
struct Scaled {
    Nat r, s, half_ulp;
    int k = 0;
    bool even = false, uneven = false;

    // `shortest`: k is the one of the shortest digits, which may round up to a power of ten
    void of(double v, bool shortest)
    {
        const std::uint64_t bits = std::bit_cast<std::uint64_t>(v);
        std::uint64_t m = bits & ((std::uint64_t{1} << 52) - 1);
        int e = static_cast<int>(bits >> 52 & 0x7ff);
        uneven = m == 0 && e > 1;
        if (e != 0)
            m |= std::uint64_t{1} << 52;
        else
            e = 1;
        e -= 1075;
        even = (m & 1) == 0;
        // floor(log10(2**p)), p the exponent of v's top bit: k, or one less
        const int p = e + std::bit_width(m) - 1;
        k = static_cast<int>((std::int64_t{p} * 315653) >> 20);
        // v = m * 2**e: a factor of 4 makes the half distances whole
        int twos_r = e + 2, twos_s = 2;
        if (k > 0)
            twos_s += k;
        else
            twos_r -= k;
        int least = twos_r < twos_s ? twos_r : twos_s;
        // (half_ulp has two twos fewer than r, one fewer where not uneven)
        const int twos_h = twos_r - (uneven ? 2 : 1);
        least = twos_h < least ? twos_h : least;
        r.set(m);
        s.set(1);
        half_ulp.set(1);
        if (k > 0) {
            s.times_power_of_5(k);
        } else if (k < 0) {
            r.times_power_of_5(-k);
            half_ulp.times_power_of_5(-k);
        }
        r.shift_left(twos_r - least);
        s.shift_left(twos_s - least);
        half_ulp.shift_left(twos_h - least);
        if (up(shortest)) {
            k++;
            s.times(10);
        }
    }
    // whether the digits start one place higher: r / s, with what may be added to it, reaches 10
    bool up(bool shortest) const
    {
        Nat ten, top;
        ten.copy(s);
        ten.times(10);
        top.copy(r);
        if (shortest)
            add_above(top);
        const int c = top.compare(ten);
        return c > 0 || (c == 0 && (!shortest || even));
    }
    void add_above(Nat& to) const
    {
        to.add(half_ulp);
        if (uneven)
            to.add(half_ulp);
    }
    // the next digit; r is what is left, not yet times 10
    int digit()
    {
        int d = 0;
        while (r.compare(s) >= 0) {
            r.subtract(s);
            d++;
        }
        return d;
    }
    // what is left against half a unit of the last digit
    int against_half() const
    {
        Nat twice;
        twice.copy(r);
        twice.add(r);
        return twice.compare(s);
    }
};

// The shortest digits that read back as v, the nearest to it of those; their number.
inline int shortest(double v, char* digits, int& k)
{
    Scaled x;
    x.of(v, true);
    k = x.k;
    for (int n = 0;;) {
        int d = x.digit();
        const int below = x.r.compare(x.half_ulp);
        Nat top;
        top.copy(x.r);
        x.add_above(top);
        const int above = top.compare(x.s);
        const bool low = below < 0 || (below == 0 && x.even), high = above > 0 || (above == 0 && x.even);
        if (low || high) {
            const int half = x.against_half();
            if (high && (!low || half > 0 || (half == 0 && (d & 1) != 0)))
                d++;
            digits[n++] = static_cast<char>('0' + d);
            return n;
        }
        digits[n++] = static_cast<char>('0' + d);
        x.r.times(10);
        x.half_ulp.times(10);
    }
}

// v to `count` digits (0 or fewer: only what rounds up to one), half to even; their number is
// count, or one more with k one higher where they round up to a power of ten and `places`
// (count is of places after the point, not of digits).
inline int rounded(double v, int count, bool places, char* digits, int& k)
{
    Scaled x;
    x.of(v, false);
    k = x.k;
    if (places)
        count += k + 1;
    if (count < 0)
        return 0;
    int n = 0;
    if (count == 0) {
        x.s.times(10);   // (against half of ten times the first digit's unit)
        if (x.against_half() <= 0)
            return 0;
        digits[n++] = '1';
        k++;
        return n;
    }
    for (;;) {
        digits[n++] = static_cast<char>('0' + x.digit());
        if (n == count)
            break;
        if (x.r.n == 0) {
            std::memset(digits + n, '0', static_cast<std::size_t>(count - n));
            return count;
        }
        x.r.times(10);
    }
    const int half = x.against_half();
    if (half < 0 || (half == 0 && ((digits[n - 1] - '0') & 1) == 0))
        return n;
    int i = n;
    while (i > 0 && digits[i - 1] == '9')
        digits[--i] = '0';
    if (i > 0) {
        digits[i - 1]++;
        return n;
    }
    digits[0] = '1';   // 99.9 is 100: ones and zeros, the point one place on
    k++;
    if (places)
        digits[n++] = '0';
    return n;
}

inline char* put_exponent(char* p, int k)
{
    *p++ = 'e';
    *p++ = k < 0 ? '-' : '+';
    const int a = k < 0 ? -k : k;
    if (a >= 100)
        *p++ = static_cast<char>('0' + a / 100);
    *p++ = static_cast<char>('0' + a / 10 % 10);
    *p++ = static_cast<char>('0' + a % 10);
    return p;
}

// std::to_chars(first, last, v, scientific[, precision]) and (..., fixed, precision) of a finite v,
// into a buffer with room for the text (its caller's to see to); precision below 0: the shortest.
// The text's end.
inline char* scientific(char* p, double v, int precision)
{
    if (std::bit_cast<std::uint64_t>(v) >> 63 != 0) {
        *p++ = '-';
        v = -v;
    }
    int k = 0, n = 1;
    if (v == 0) {
        n = precision < 0 ? 1 : precision + 1;
        std::memset(p + 1, '0', static_cast<std::size_t>(n));
    } else {
        n = precision < 0 ? shortest(v, p + 1, k) : rounded(v, precision + 1, false, p + 1, k);
    }
    p[0] = p[1];
    p[1] = '.';
    return put_exponent(p + (n > 1 ? n + 1 : 1), k);
}
inline char* fixed(char* p, double v, int precision)
{
    if (std::bit_cast<std::uint64_t>(v) >> 63 != 0) {
        *p++ = '-';
        v = -v;
    }
    int k = 0;
    // (the digits go one place on, where the point has its room)
    const int n = v == 0 ? 0 : rounded(v, precision, true, p + 1, k);
    if (n == 0) {
        std::memset(p, '0', static_cast<std::size_t>(precision) + 2);
    } else if (k < 0) {   // 0.00ddd: n digits end at the last place
        std::memmove(p + 2 + precision - n, p + 1, static_cast<std::size_t>(n));
        std::memset(p, '0', static_cast<std::size_t>(2 + precision - n));
    } else {
        std::memmove(p, p + 1, static_cast<std::size_t>(k) + 1);
        p[k + 1] = '.';
        return p + k + 1 + (precision > 0 ? precision + 1 : 0);
    }
    p[1] = '.';
    return p + 1 + (precision > 0 ? precision + 1 : 0);
}

}  // namespace snakehead::small_float

namespace snakehead::detail {

// The text of a finite float into a buffer with room for it, and its end: with the shortest digits
// that read back as it, in scientific form; with a precision, in either form.
inline char* shortest_scientific(char* first, [[maybe_unused]] char* last, double v)
{
#if defined(SNAKEHEAD_MCU)
    return small_float::scientific(first, v, -1);
#else
    return std::to_chars(first, last, v, std::chars_format::scientific).ptr;
#endif
}
inline char* float_chars(char* first, [[maybe_unused]] char* last, double v, std::chars_format f, int precision)
{
#if defined(SNAKEHEAD_MCU)
    return f == std::chars_format::fixed ? small_float::fixed(first, v, precision) : small_float::scientific(first, v, precision);
#else
    return std::to_chars(first, last, v, f, precision).ptr;
#endif
}

}  // namespace snakehead::detail

#endif
