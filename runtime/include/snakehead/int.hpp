// SPDX-License-Identifier: MIT AND PSF-2.0
// Snakehead runtime, int: snakehead::Int, the fixed-width integers, int and float together,
// and the slice positions (slice_range, core.cpp). Included by core.hpp after errors.hpp, not on
// its own. The code is core.hpp's, moved here.
//
// mod(double, double) and floordiv(double, double) are adapted from CPython 3.14's
// Objects/floatobject.c (float_rem and _float_div_mod), and the slice positions (slice_range,
// core.cpp) from Objects/sliceobject.c (PySlice_Unpack, PySlice_AdjustIndices; written by Jim
// Hugunin and Chris Chase): Copyright (c) 2001 Python Software Foundation; All Rights Reserved.
// Used under the PSF License Agreement, with the rest of CPython's LICENSE
// (snakehead/runtime/LICENSE-CPYTHON). Changes: two C++ functions instead of one with two
// results, and a zero divisor a ZeroDivisionError left pending; a slice's bounds given or not,
// its step already checked.
#pragma once

SNAKEHEAD_EXPORT namespace snakehead {

// -- snakehead::Int: Python's int ------------------------------------------------------------
//
// 64 bits, and its arithmetic wraps modulo 2**64 as i64's does: nothing raises OverflowError
// (the specification, section 3.3 and 8.1 item 20). Where the compiler
// proves a value's range it writes std::int64_t instead. There is no implicit conversion back
// to std::int64_t, so no signed C++ arithmetic, whose overflow is undefined, happens by accident.

namespace detail {
// A C++ integer an Int is compared with as an integer (a literal, a std::int64_t range()
// counter or constant, a std::size_t, bool): one of 64 bits or fewer.
template <class T>
concept int_operand = std::is_integral_v<T> && sizeof(T) <= sizeof(std::int64_t);
// The one kind of operand that does not convert to std::int64_t exactly: an unsigned 64-bit
// integer, which is compared through its sign first.
template <class T>
inline constexpr bool wide_unsigned = std::is_unsigned_v<T> && sizeof(T) == sizeof(std::int64_t);
}  // namespace detail

class Int {
public:
    constexpr Int() = default;
    inline constexpr Int(std::int64_t v) : v_(v) {}
    // No silent float to int: int(x) is snakehead::to_int, which checks the range.
    template <class F>
        requires std::is_floating_point_v<F>
    Int(F) = delete;
    inline constexpr Int(int v) : v_(v) {}
    inline constexpr std::int64_t value() const { return v_; }

    // + - * wrap modulo 2**64, as i64 does (specification 3.3): computed on
    // 64 unsigned bits and converted back, which keeps the low bits (C++20), so no signed
    // overflow (undefined in C++) is ever evaluated.
    friend SNAKEHEAD_INLINE constexpr Int operator+(Int a, Int b) { return wrap(bits(a.v_) + bits(b.v_)); }
    friend SNAKEHEAD_INLINE constexpr Int operator-(Int a, Int b) { return wrap(bits(a.v_) - bits(b.v_)); }
    friend SNAKEHEAD_INLINE constexpr Int operator*(Int a, Int b) { return wrap(bits(a.v_) * bits(b.v_)); }
    // n * 0: the literal 0 is also a null pointer constant, which converts to a str (s * n) or a
    // list handle (xs * n) as well as to an Int; an exact match for an int ends the ambiguity.
    friend SNAKEHEAD_INLINE Int operator*(Int a, int b) { return a * Int(b); }
    friend SNAKEHEAD_INLINE Int operator*(int a, Int b) { return Int(a) * b; }
    friend SNAKEHEAD_INLINE constexpr Int operator-(Int a) { return Int(0) - a; }
    // Python's %: the sign of the divisor. The compiler writes the operator for a constant
    // divisor other than zero; a zero one leaves ZeroDivisionError pending and gives 0 (the
    // generated code's form for a divisor that may be zero is mod(a, b, out), below).
    friend SNAKEHEAD_INLINE Int operator%(Int a, Int b)
    {
        if (b.v_ == 0) [[unlikely]]
            return raise_zero_division(), Int{};
        // neither negative (most of them: an index, a counter, a generator's state): the
        // unsigned remainder is Python's, with no sign to put right
        if ((a.v_ | b.v_) >= 0) [[likely]]
            return static_cast<std::int64_t>(static_cast<std::uint64_t>(a.v_) % static_cast<std::uint64_t>(b.v_));
        if (b.v_ == -1)
            return 0;
        std::int64_t m = a.v_ % b.v_;
        return (m != 0 && ((m < 0) != (b.v_ < 0))) ? m + b.v_ : m;
    }
    // & | ^ ~ never overflow (two's complement agrees with Python's infinite one here)
    friend constexpr Int operator&(Int a, Int b) { return a.v_ & b.v_; }
    friend constexpr Int operator|(Int a, Int b) { return a.v_ | b.v_; }
    friend constexpr Int operator^(Int a, Int b) { return a.v_ ^ b.v_; }
    friend constexpr Int operator~(Int a) { return ~a.v_; }
    SNAKEHEAD_INLINE Int& operator+=(Int b) { return *this = *this + b; }
    SNAKEHEAD_INLINE Int& operator-=(Int b) { return *this = *this - b; }
    SNAKEHEAD_INLINE Int& operator*=(Int b) { return *this = *this * b; }

    // Written out rather than `= default`ed through <=>: MSVC wants <compare> in
    // every translation unit that compares, which a module importer may not have.
    friend constexpr bool operator==(Int a, Int b) { return a.v_ == b.v_; }
    friend constexpr bool operator!=(Int a, Int b) { return a.v_ != b.v_; }
    friend constexpr bool operator<(Int a, Int b) { return a.v_ < b.v_; }
    friend constexpr bool operator<=(Int a, Int b) { return a.v_ <= b.v_; }
    friend constexpr bool operator>(Int a, Int b) { return a.v_ > b.v_; }
    friend constexpr bool operator>=(Int a, Int b) { return a.v_ >= b.v_; }

    // Against a C++ integer, as integers. Without these, `x != 1` and the bound test of
    // `for i in range(n)` (a std::int64_t against an Int) would take the (Int, double)
    // overloads below, an integer converting to double by a standard conversion and to Int
    // only by a user-defined one: slower, and wrong past 2**53 (n == 2**53 + 1 for n = 2**53).
    template <detail::int_operand T>
    friend constexpr bool operator==(Int a, T b)
    {
        if constexpr (detail::wide_unsigned<T>)
            return a.v_ >= 0 && static_cast<std::uint64_t>(a.v_) == b;
        else
            return a.v_ == static_cast<std::int64_t>(b);
    }
    template <detail::int_operand T>
    friend constexpr bool operator!=(Int a, T b) { return !(a == b); }
    template <detail::int_operand T>
    friend constexpr bool operator<(Int a, T b)
    {
        if constexpr (detail::wide_unsigned<T>)
            return a.v_ < 0 || static_cast<std::uint64_t>(a.v_) < b;
        else
            return a.v_ < static_cast<std::int64_t>(b);
    }
    template <detail::int_operand T>
    friend constexpr bool operator>(Int a, T b)
    {
        if constexpr (detail::wide_unsigned<T>)
            return a.v_ >= 0 && static_cast<std::uint64_t>(a.v_) > b;
        else
            return a.v_ > static_cast<std::int64_t>(b);
    }
    template <detail::int_operand T>
    friend constexpr bool operator<=(Int a, T b) { return !(a > b); }
    template <detail::int_operand T>
    friend constexpr bool operator>=(Int a, T b) { return !(a < b); }
    template <detail::int_operand T>
    friend constexpr bool operator==(T a, Int b) { return b == a; }
    template <detail::int_operand T>
    friend constexpr bool operator!=(T a, Int b) { return b != a; }
    template <detail::int_operand T>
    friend constexpr bool operator<(T a, Int b) { return b > a; }
    template <detail::int_operand T>
    friend constexpr bool operator<=(T a, Int b) { return b >= a; }
    template <detail::int_operand T>
    friend constexpr bool operator>(T a, Int b) { return b < a; }
    template <detail::int_operand T>
    friend constexpr bool operator>=(T a, Int b) { return b <= a; }

private:
    static SNAKEHEAD_INLINE constexpr std::uint64_t bits(std::int64_t v) { return static_cast<std::uint64_t>(v); }
    static SNAKEHEAD_INLINE constexpr std::int64_t wrap(std::uint64_t v) { return static_cast<std::int64_t>(v); }

    std::int64_t v_ = 0;
};

// The operations that can raise have two forms (COMPILER.md "Exceptions", question 1, "The
// forms"): f(a, b, out), which the generated code tests where it is (SNK_REQUIRE): false when
// the error is pending, out untouched; and f(a, b), the value, 0 with the error pending (the
// compiler's form for a constant operand that cannot fail, and the runtime's own).

// a // b (no C++ operator spells it); the most negative int // -1 wraps to itself.
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool floordiv(Int a, Int b, Int& out)
{
    if (b.value() == 0) [[unlikely]]
        return raise_zero_division(), false;
    if (b.value() == -1) {
        out = -a;
        return true;
    }
    std::int64_t q = a.value() / b.value();
    out = ((a.value() % b.value() != 0) && ((a.value() < 0) != (b.value() < 0))) ? q - 1 : q;
    return true;
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int floordiv(Int a, Int b)
{
    Int r;
    (void)floordiv(a, b, r);
    return r;
}

// a % b
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool mod(Int a, Int b, Int& out)
{
    if (b.value() == 0) [[unlikely]]
        return raise_zero_division(), false;
    out = a % b;
    return true;
}

// a ** n for a constant n >= 0 (the only int power the compiler allows: CPython's result
// is a float for a negative n), wrapped modulo 2**64 as every product is. Squares only while
// a higher bit needs them.
SNAKEHEAD_INLINE Int ipow(Int a, std::int64_t n)
{
    Int r = 1;
    while (n > 0) {
        if (n & 1)
            r = r * a;
        n >>= 1;
        if (n > 0)
            a = a * a;
    }
    return r;
}

// a ** n for an exponent known only when it runs. A negative n gives a float in CPython,
// which an int expression cannot hold: a ValueError (0 ** -n is CPython's own
// ZeroDivisionError). It wraps as ipow's does.
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool ipow(Int a, Int n, Int& out)
{
    if (n.value() < 0) [[unlikely]] {
        if (a.value() == 0)
            return raise_kind(FaultKind::ZeroDivisionError, "zero to a negative power"), false;
        return raise_kind(FaultKind::ValueError, "an int to a negative power (CPython gives a float)"), false;
    }
    out = ipow(a, n.value());
    return true;
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int ipow(Int a, Int n)
{
    Int r;
    (void)ipow(a, n, r);
    return r;
}

// A bound of a slice: an int, or omitted (None, written nullptr), whose meaning depends on
// the step's sign.
struct Bound {
    inline Bound(std::nullptr_t) {}
    inline Bound(Int i) : given(true), value(i.value()) {}
    inline Bound(std::int64_t i) : given(true), value(i) {}
    inline Bound(int i) : given(true), value(i) {}
    bool given = false;
    std::int64_t value = 0;
};

// The positions a slice [start:stop:step] takes of a sequence of length n, as CPython's
// PySlice_Unpack and PySlice_AdjustIndices compute them: the first, the step and the count.
// The step is not zero (check_step: the check is inlined, so that a fault is reported at the
// generated line).
struct SliceRange {
    std::int64_t start, step, count;
};
SliceRange slice_range(Bound start, Bound stop, Int step, std::int64_t n);
SNAKEHEAD_INLINE void check_step(Int step)
{
    if (step.value() == 0) [[unlikely]]
        fault(FaultKind::ValueError, "slice step cannot be zero");
}

// a << n and a >> n: a negative count is a ValueError, as CPython raises (not an overflow);
// << keeps the low 64 bits, so a count of 64 or more leaves none; >> by 63 or more leaves the
// sign.
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool lshift(Int a, Int n, Int& out)
{
    if (n.value() < 0) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "negative shift count"), false;
    out = n.value() >= 64 ? std::int64_t(0) : static_cast<std::int64_t>(static_cast<std::uint64_t>(a.value()) << n.value());
    return true;
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int lshift(Int a, Int n)
{
    Int r;
    (void)lshift(a, n, r);
    return r;
}

// (a << n) & mask where the mask is not negative (the compiler writes it for a constant mask:
// `(x << 13) & 0xFFFFFFFF`, how Python code keeps a shift to 32 bits). The mask's bits are
// among the low 63, and those of a << n are the same whether or not the whole of it fits 64
// bits, so this is CPython's value for every a (where the wrapped lshift would differ from
// CPython's unbounded one, the mask hides it); a count of 63 or more leaves none of them set.
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool lshift_masked(Int a, Int n, std::int64_t mask, Int& out)
{
    if (n.value() < 0) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "negative shift count"), false;
    out = n.value() >= 63 ? std::int64_t(0)
                          : static_cast<std::int64_t>((static_cast<std::uint64_t>(a.value()) << n.value())
                                                      & static_cast<std::uint64_t>(mask));
    return true;
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int lshift_masked(Int a, Int n, std::int64_t mask)
{
    Int r;
    (void)lshift_masked(a, n, mask, r);
    return r;
}

SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool rshift(Int a, Int n, Int& out)
{
    if (n.value() < 0) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "negative shift count"), false;
    out = n.value() >= 63 ? (a.value() < 0 ? std::int64_t(-1) : std::int64_t(0)) : a.value() >> n.value();
    return true;
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int rshift(Int a, Int n)
{
    Int r;
    (void)rshift(a, n, r);
    return r;
}

// -- fixed-width integers ----------------------------------------------------------------
// i8 ... u64 keep their type through arithmetic and wrap modulo their width, as C++'s
// unsigned arithmetic does (specification 3.3): nothing overflows. The
// compiler names T, so that an operand of another C++ type converts to it. + - * & | ^ and
// unary - and ~ are done on 64 unsigned bits and converted back, which keeps the low bits
// (C++20); 8- and 16-bit operands never reach C++'s int, whose overflow is undefined.
template <class T>
SNAKEHEAD_INLINE constexpr std::uint64_t fixed_bits_(T v) { return static_cast<std::uint64_t>(v); }
template <class T>
SNAKEHEAD_INLINE constexpr T fixed_add(T a, T b) { return static_cast<T>(fixed_bits_(a) + fixed_bits_(b)); }
template <class T>
SNAKEHEAD_INLINE constexpr T fixed_sub(T a, T b) { return static_cast<T>(fixed_bits_(a) - fixed_bits_(b)); }
template <class T>
SNAKEHEAD_INLINE constexpr T fixed_mul(T a, T b) { return static_cast<T>(fixed_bits_(a) * fixed_bits_(b)); }
template <class T>
SNAKEHEAD_INLINE constexpr T fixed_and(T a, T b) { return static_cast<T>(fixed_bits_(a) & fixed_bits_(b)); }
template <class T>
SNAKEHEAD_INLINE constexpr T fixed_or(T a, T b) { return static_cast<T>(fixed_bits_(a) | fixed_bits_(b)); }
template <class T>
SNAKEHEAD_INLINE constexpr T fixed_xor(T a, T b) { return static_cast<T>(fixed_bits_(a) ^ fixed_bits_(b)); }
template <class T>
SNAKEHEAD_INLINE constexpr T fixed_neg(T a) { return static_cast<T>(std::uint64_t{0} - fixed_bits_(a)); }
template <class T>
SNAKEHEAD_INLINE constexpr T fixed_invert(T a) { return static_cast<T>(~fixed_bits_(a)); }

// a << n and a >> n, n an int: a negative count is a ValueError, as CPython raises. << keeps
// the low bits, so a count of 64 or more leaves none; >> of an unsigned value shifts zeros in,
// of a signed one the sign (Python's floor).
template <class T>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool fixed_lshift(T a, std::int64_t n, T& out)
{
    if (n < 0) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "negative shift count"), false;
    out = n >= 64 ? T{0} : static_cast<T>(fixed_bits_(a) << n);
    return true;
}
template <class T>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE T fixed_lshift(T a, std::int64_t n)
{
    T r{};
    (void)fixed_lshift<T>(a, n, r);
    return r;
}
template <class T>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool fixed_rshift(T a, std::int64_t n, T& out)
{
    if (n < 0) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "negative shift count"), false;
    if constexpr (std::is_unsigned_v<T>)
        out = n >= 64 ? T{0} : static_cast<T>(fixed_bits_(a) >> n);
    else
        out = static_cast<T>(static_cast<std::int64_t>(a) >> (n >= 63 ? 63 : n));
    return true;
}
template <class T>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE T fixed_rshift(T a, std::int64_t n)
{
    T r{};
    (void)fixed_rshift<T>(a, n, r);
    return r;
}

// a // b and a % b: Python's floor, wrapped (i64's minimum // -1 is itself); a zero divisor
// is a ZeroDivisionError, as CPython raises.
template <class T>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool fixed_floordiv(T a, T b, T& out)
{
    if (b == 0) [[unlikely]]
        return raise_zero_division(), false;
    if constexpr (std::is_unsigned_v<T>) {
        out = static_cast<T>(a / b);
    } else if (b == -1) {
        out = fixed_neg(a);
    } else {
        const std::int64_t x = a, y = b, q = x / y;
        out = static_cast<T>((x % y != 0 && ((x < 0) != (y < 0))) ? q - 1 : q);
    }
    return true;
}
template <class T>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE T fixed_floordiv(T a, T b)
{
    T r{};
    (void)fixed_floordiv<T>(a, b, r);
    return r;
}
template <class T>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool fixed_mod(T a, T b, T& out)
{
    if (b == 0) [[unlikely]]
        return raise_zero_division(), false;
    if constexpr (std::is_unsigned_v<T>) {
        out = static_cast<T>(a % b);
    } else if (b == -1) {
        out = T{0};
    } else {
        const std::int64_t x = a, y = b, m = x % y;
        out = static_cast<T>((m != 0 && ((m < 0) != (y < 0))) ? m + y : m);
    }
    return true;
}
template <class T>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE T fixed_mod(T a, T b)
{
    T r{};
    (void)fixed_mod<T>(a, b, r);
    return r;
}

// A u64 compared with an int, another u64 or a float, by value as CPython compares them: an
// integer against an integer through std::cmp_less, which compares a signed and an unsigned one
// as numbers; against a float exactly (no rounding of the integer), a NaN unordered.
SNAKEHEAD_INLINE constexpr std::int64_t cmp_operand_(Int v) { return v.value(); }
template <class T>
SNAKEHEAD_INLINE constexpr T cmp_operand_(T v) { return v; }
// -1, 0 or 1; 2 where a NaN leaves them unordered
SNAKEHEAD_INLINE int cmp3_u64_float_(std::uint64_t v, double d)
{
    if (d != d)
        return 2;
    if (d < 0.0)
        return 1;
    if (d >= 18446744073709551616.0)
        return -1;
    const double whole = std::floor(d);
    const auto i = static_cast<std::uint64_t>(whole);
    if (v != i)
        return v < i ? -1 : 1;
    return whole < d ? -1 : 0;
}
template <class A, class B>
SNAKEHEAD_INLINE int cmp3_(A a0, B b0)
{
    const auto a = cmp_operand_(a0);
    const auto b = cmp_operand_(b0);
    if constexpr (std::is_floating_point_v<decltype(b)>) {
        return cmp3_u64_float_(a, b);   // a is the u64 (one side always is)
    } else if constexpr (std::is_floating_point_v<decltype(a)>) {
        const int r = cmp3_u64_float_(b, a);
        return r == 2 ? 2 : -r;
    } else {
        return std::cmp_less(a, b) ? -1 : std::cmp_equal(a, b) ? 0 : 1;
    }
}
template <class A, class B>
SNAKEHEAD_INLINE bool cmp_eq(A a, B b) { return cmp3_(a, b) == 0; }
template <class A, class B>
SNAKEHEAD_INLINE bool cmp_ne(A a, B b) { return cmp3_(a, b) != 0; }
template <class A, class B>
SNAKEHEAD_INLINE bool cmp_lt(A a, B b) { return cmp3_(a, b) == -1; }
template <class A, class B>
SNAKEHEAD_INLINE bool cmp_le(A a, B b) { const int r = cmp3_(a, b); return r == -1 || r == 0; }
template <class A, class B>
SNAKEHEAD_INLINE bool cmp_gt(A a, B b) { return cmp3_(a, b) == 1; }
template <class A, class B>
SNAKEHEAD_INLINE bool cmp_ge(A a, B b) { const int r = cmp3_(a, b); return r == 1 || r == 0; }

// float(i)
inline double to_float(Int i) { return static_cast<double>(i.value()); }

// -- int and float together --------------------------------------------------------------

namespace detail {
inline constexpr std::int64_t exact_in_double = std::int64_t(1) << 53;
inline constexpr bool exact(std::int64_t v) { return v >= -exact_in_double && v <= exact_in_double; }
double truediv_rounded(std::int64_t a, std::int64_t b);
// |a| / |b| correctly rounded, negated when negative: the magnitudes of a u64 or an int
double truediv_magnitudes(std::uint64_t a, std::uint64_t b, bool negative);
inline std::uint64_t magnitude_(std::int64_t v) { return v < 0 ? std::uint64_t(0) - static_cast<std::uint64_t>(v) : static_cast<std::uint64_t>(v); }
}  // namespace detail

// a / b for ints: the quotient correctly rounded, as CPython gives it. Converting
// both to double first would round twice once |a| or |b| exceeds 2^53.
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool truediv(Int a, Int b, double& out)
{
    if (b.value() == 0) [[unlikely]]
        return raise_zero_division(), false;
    if (detail::exact(a.value()) && detail::exact(b.value()))
        out = static_cast<double>(a.value()) / static_cast<double>(b.value());
    else
        out = detail::truediv_rounded(a.value(), b.value());
    return true;
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double truediv(Int a, Int b)
{
    double r = 0.0;
    (void)truediv(a, b, r);
    return r;
}

// a / b with a u64 operand (Check.fixed_binop): the u64 itself, above 2**63 - 1 too. Named
// apart, so that an int literal never converts to std::uint64_t
// (calls: the flag form, 0 with the error pending)
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double truediv_u64_int(std::uint64_t a, Int b)
{
    if (b.value() == 0) [[unlikely]]
        return raise_zero_division(), 0.0;
    return detail::truediv_magnitudes(a, detail::magnitude_(b.value()), b.value() < 0);
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double truediv_int_u64(Int a, std::uint64_t b)
{
    if (b == 0) [[unlikely]]
        return raise_zero_division(), 0.0;
    return detail::truediv_magnitudes(detail::magnitude_(a.value()), b, a.value() < 0);
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double truediv_u64(std::uint64_t a, std::uint64_t b)
{
    if (b == 0) [[unlikely]]
        return raise_zero_division(), 0.0;
    return detail::truediv_magnitudes(a, b, false);
}

// a / b for floats: a zero divisor is a ZeroDivisionError instead of giving inf or nan.
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool div(double a, double b, double& out)
{
    if (b == 0.0) [[unlikely]]
        return raise_zero_division(), false;
    out = a / b;
    return true;
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double div(double a, double b)
{
    double r = 0.0;
    (void)div(a, b, r);
    return r;
}

// a % b and a // b for floats, as CPython's float_rem and float_divmod compute them.
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool mod(double a, double b, double& out)
{
    if (b == 0.0) [[unlikely]]
        return raise_zero_division(), false;
    double m = std::fmod(a, b);
    if (m != 0.0) {
        if ((b < 0.0) != (m < 0.0))
            m += b;
    } else {
        m = std::copysign(0.0, b);
    }
    out = m;
    return true;
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double mod(double a, double b)
{
    double r = 0.0;
    (void)mod(a, b, r);
    return r;
}

SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool floordiv(double a, double b, double& out)
{
    if (b == 0.0) [[unlikely]]
        return raise_zero_division(), false;
    double m = std::fmod(a, b);
    double d = (a - m) / b;
    if (m != 0.0 && (b < 0.0) != (m < 0.0))
        d -= 1.0;
    if (d != 0.0) {
        double f = std::floor(d);
        if (d - f > 0.5)
            f += 1.0;
        out = f;
    } else {
        out = std::copysign(0.0, a / b);
    }
    return true;
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double floordiv(double a, double b)
{
    double r = 0.0;
    (void)floordiv(a, b, r);
    return r;
}

// a / b and a % b of a type parameter constrained to int and float: one name for both (not
// truediv itself, which a raw std::int64_t operand must not take as a double).
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double param_truediv(Int a, Int b) { return truediv(a, b); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double param_truediv(double a, double b) { return div(a, b); }
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool param_truediv(Int a, Int b, double& out) { return truediv(a, b, out); }
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool param_truediv(double a, double b, double& out) { return div(a, b, out); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int mod(Int a, Int b) { return a % b; }

// a ** b for floats. 0.0 to a negative power is a ZeroDivisionError and a finite result
// beyond double a catchable OverflowError (SPEC.md 4.3), as CPython raises. A negative base
// to a fractional power is a nan, with no error (SPEC.md 4.3 row 5: CPython gives a complex number there; math.pow and
// math.sqrt keep CPython's ValueError).
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool fpow(double a, double b, double& out)
{
    if (a == 0.0 && b < 0.0) [[unlikely]]
        return raise_kind(FaultKind::ZeroDivisionError, "zero to a negative power"), false;
    const double r = std::pow(a, b);
    if (std::isinf(r) && std::isfinite(a) && std::isfinite(b)) [[unlikely]]
        return raise_float_range(), false;
    out = r;
    return true;
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double fpow(double a, double b)
{
    double r = 0.0;
    (void)fpow(a, b, r);
    return r;
}

namespace detail {
// i against d, exactly as CPython compares an int with a float: -1, 0 or 1, and
// 2 when d is nan (every comparison false but !=).
SNAKEHEAD_INLINE int compare_exact(std::int64_t i, double d)
{
    if (d != d)
        return 2;
    if (exact(i)) {
        const double x = static_cast<double>(i);
        return x < d ? -1 : (x > d ? 1 : 0);
    }
    if (d >= 9223372036854775808.0)   // 2^63, also inf
        return -1;
    if (d < -9223372036854775808.0)
        return 1;
    const auto whole = static_cast<std::int64_t>(d);   // exact: d is within int64
    if (i != whole)
        return i < whole ? -1 : 1;
    const double fraction = d - static_cast<double>(whole);
    return fraction > 0.0 ? -1 : (fraction < 0.0 ? 1 : 0);
}
}  // namespace detail

// Int against double, exactly (9007199254740993 == 9007199254740992.0 is False).
SNAKEHEAD_INLINE bool operator==(Int a, double b) { return detail::compare_exact(a.value(), b) == 0; }
SNAKEHEAD_INLINE bool operator!=(Int a, double b) { return detail::compare_exact(a.value(), b) != 0; }
SNAKEHEAD_INLINE bool operator<(Int a, double b) { return detail::compare_exact(a.value(), b) == -1; }
SNAKEHEAD_INLINE bool operator<=(Int a, double b)
{
    const int c = detail::compare_exact(a.value(), b);
    return c == -1 || c == 0;
}
SNAKEHEAD_INLINE bool operator>(Int a, double b) { return detail::compare_exact(a.value(), b) == 1; }
SNAKEHEAD_INLINE bool operator>=(Int a, double b)
{
    const int c = detail::compare_exact(a.value(), b);
    return c == 1 || c == 0;
}
SNAKEHEAD_INLINE bool operator==(double a, Int b) { return b == a; }
SNAKEHEAD_INLINE bool operator!=(double a, Int b) { return b != a; }
SNAKEHEAD_INLINE bool operator<(double a, Int b) { return b > a; }
SNAKEHEAD_INLINE bool operator<=(double a, Int b) { return b >= a; }
SNAKEHEAD_INLINE bool operator>(double a, Int b) { return b < a; }
SNAKEHEAD_INLINE bool operator>=(double a, Int b) { return b <= a; }

}  // namespace snakehead
