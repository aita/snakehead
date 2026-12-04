// Snakehead runtime, core: faults, snakehead::Int, objects, user exceptions, and the
// guards that hide setjmp (try_finally, with_, guarded_call, guarded_loop).
//
// The heap and the collector are snakehead::gc's (snakehead/gc/gc.hpp): this runtime adds what
// Snakehead needs on top of them (make<T>, Handle<T>, the descriptor's names and ancestors,
// faults for what the collector reports as a status).
//
// mod(double, double) and floordiv(double, double) are adapted from CPython 3.14's
// Objects/floatobject.c (float_rem and _float_div_mod), and the slice positions (slice_range,
// core.cpp) from Objects/sliceobject.c (PySlice_Unpack, PySlice_AdjustIndices; written by Jim
// Hugunin and Chris Chase): Copyright (c) 2001 Python Software Foundation; All Rights Reserved.
// Used under the PSF License Agreement, with the rest of CPython's LICENSE
// (snakehead/runtime/LICENSE-CPYTHON). Changes: two C++ functions instead of one with two
// results, and a zero divisor a fault; a slice's bounds given or not, its step already checked.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <cmath>
#include <compare>
#include <csetjmp>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <initializer_list>
#include <new>
#include <tuple>
#include <type_traits>
#include <utility>
#include <variant>
#include <vector>
// The collector, plain C++ on the standard library (as the module snakehead, snakehead.cppm includes it
// in its global module fragment: it is not attached to the module). Its debug checks are on
// with Snakehead's.
#if defined(SNAKEHEAD_DEBUG) && !defined(SNAKEHEAD_GC_DEBUG)
#define SNAKEHEAD_GC_DEBUG 1
#endif
#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/ref.hpp"
#endif

// The runtime can also be used as the C++ module `snakehead` (runtime/modules/
// snakehead.cppm), which includes these headers with SNAKEHEAD_EXPORT set to `export`.
#ifndef SNAKEHEAD_EXPORT
#define SNAKEHEAD_EXPORT
#endif

#if defined(_MSC_VER) && !defined(__clang__)
#include <intrin.h>
#define SNAKEHEAD_COLD __declspec(noinline)
#define SNAKEHEAD_NOINLINE __declspec(noinline)
#define SNAKEHEAD_INLINE __forceinline
#else
#define SNAKEHEAD_COLD [[gnu::cold]] [[gnu::noinline]]
#define SNAKEHEAD_NOINLINE [[gnu::noinline]]
#define SNAKEHEAD_INLINE __attribute__((always_inline)) inline
#endif

// `inline` is written out on every function defined inside a class here that is not a template's.
// As the module `snakehead` these headers are a module interface, where a function defined in its
// class is not implicitly inline (C++20, [dcl.inline]); and clang 18 does not take `constexpr`
// as inline there either. A function without it is one definition in the runtime's object, and
// every use in generated code a call: snakehead::Int's constructor and value() were, which made
// integer code 3 to 5 times slower with clang 18 (docs/design/xm1-serial-slice.md).
// tests/runtime_test.py checks that the interface's object defines no function.

SNAKEHEAD_EXPORT namespace snakehead {

// -- faults ------------------------------------------------------------------------------
//
// A fault is reported where it happened by the return address of the fault
// function: the checks are inlined into the generated function, so that
// address is inside it, and debug information (and later the compiler's source
// map) turns it into a C++ and a Python line. No location is passed at the
// check, which keeps `a + b` and `xs[i]` plain.

enum class FaultKind : std::uint8_t {
    IndexError,
    KeyError,
    ZeroDivisionError,
    OverflowError,
    AssertionError,
    RecursionError,
    MemoryError,
    ValueError,
    RuntimeError,   // a dict changed size during iteration
    TypeError,      // ord() of a string whose length is not 1
    AttributeError, // a field tested `is not None` that is None again where it is read
    NotImplementedError, // an abstract method's body (raise NotImplementedError, or `...`)
    Uncaught,       // a user exception that reached a host entry (fault_name: its type)
};

[[noreturn]] SNAKEHEAD_COLD void fault(FaultKind kind, const char* message);
// A fault whose message is made at the fault (a KeyError's key); the text is copied.
[[noreturn]] SNAKEHEAD_COLD void fault_message(FaultKind kind, const char* text, std::size_t size);
// fault_built's two steps: the message is copied into the runtime (any length), then raised.
void fault_stage(const char* text, std::size_t size);
[[noreturn]] SNAKEHEAD_COLD void fault_staged(FaultKind kind);

// A fault whose message is built as a std::string (or anything with data() and size()) by
// build(): the message is copied out and destroyed before the fault's longjmp, which must
// not skip a destructor (specification 4.3). Inline, so the fault is located at the caller.
template <class Build>
[[noreturn]] SNAKEHEAD_INLINE void fault_built(FaultKind kind, Build build)
{
    {
        const auto message = build();
        fault_stage(message.data(), message.size());
    }
    fault_staged(kind);
}
[[noreturn]] SNAKEHEAD_COLD void fault_index(std::int64_t index, std::int64_t length);
[[noreturn]] SNAKEHEAD_COLD void fault_store_index(std::int64_t index, std::int64_t length);
[[noreturn]] SNAKEHEAD_COLD void fault_overflow();
// xs[a:b:c] = ys with len(ys) not the slice's length (ValueError, CPython's message)
[[noreturn]] SNAKEHEAD_COLD void fault_slice_size(std::int64_t given, std::int64_t positions);
[[noreturn]] SNAKEHEAD_COLD void fault_zero_division();
[[noreturn]] SNAKEHEAD_COLD void fault_float_division();   // ZeroDivisionError for a float divisor
[[noreturn]] SNAKEHEAD_COLD void fault_recursion();
[[noreturn]] SNAKEHEAD_COLD void fault_math_domain();
[[noreturn]] void refault();   // go on outward after a cleanup
const char* fault_name();      // "IndexError", or the type of an uncaught user exception
// After script code under a host entry returned: true when it left a user exception
// pending, which becomes the entry's fault (Uncaught) and is pending no longer, so it
// cannot surface in later script code. guarded_call and guarded_loop call it.
bool entry_uncaught();

// -- snakehead::Int: Python's int ------------------------------------------------------------
//
// 64 bits; every operation that can overflow is checked and faults (the
// specification, section 3.3). Where the compiler proves a value's range it
// writes std::int64_t instead, and no check is made. There is no implicit
// conversion back to std::int64_t, so no unchecked arithmetic happens by accident.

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

    friend SNAKEHEAD_INLINE Int operator+(Int a, Int b)
    {
        std::int64_t r;
        if (add_overflows(a.v_, b.v_, r)) [[unlikely]]
            fault_overflow();
        return r;
    }
    friend SNAKEHEAD_INLINE Int operator-(Int a, Int b)
    {
        std::int64_t r;
        if (sub_overflows(a.v_, b.v_, r)) [[unlikely]]
            fault_overflow();
        return r;
    }
    friend SNAKEHEAD_INLINE Int operator*(Int a, Int b)
    {
        std::int64_t r;
        if (mul_overflows(a.v_, b.v_, r)) [[unlikely]]
            fault_overflow();
        return r;
    }
    // n * 0: the literal 0 is also a null pointer constant, which converts to a str (s * n) or a
    // list handle (xs * n) as well as to an Int; an exact match for an int ends the ambiguity.
    friend SNAKEHEAD_INLINE Int operator*(Int a, int b) { return a * Int(b); }
    friend SNAKEHEAD_INLINE Int operator*(int a, Int b) { return Int(a) * b; }
    friend SNAKEHEAD_INLINE Int operator-(Int a) { return Int(0) - a; }
    // Python's %: the sign of the divisor.
    friend SNAKEHEAD_INLINE Int operator%(Int a, Int b)
    {
        if (b.v_ == 0) [[unlikely]]
            fault_zero_division();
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
    // Each computes the wrapped result into r and returns whether it overflowed;
    // without the builtins (MSVC) the flag comes from the signs, after r is set.
    static SNAKEHEAD_INLINE bool add_overflows(std::int64_t a, std::int64_t b, std::int64_t& r)
    {
#if defined(__clang__) || defined(__GNUC__)
        return __builtin_add_overflow(a, b, &r);
#else
        r = static_cast<std::int64_t>(static_cast<std::uint64_t>(a) + static_cast<std::uint64_t>(b));
        return ((a ^ r) & (b ^ r)) < 0;
#endif
    }
    static SNAKEHEAD_INLINE bool sub_overflows(std::int64_t a, std::int64_t b, std::int64_t& r)
    {
#if defined(__clang__) || defined(__GNUC__)
        return __builtin_sub_overflow(a, b, &r);
#else
        r = static_cast<std::int64_t>(static_cast<std::uint64_t>(a) - static_cast<std::uint64_t>(b));
        return ((a ^ b) & (a ^ r)) < 0;
#endif
    }
    static SNAKEHEAD_INLINE bool mul_overflows(std::int64_t a, std::int64_t b, std::int64_t& r)
    {
#if defined(__clang__) || defined(__GNUC__)
        return __builtin_mul_overflow(a, b, &r);
#else
        std::int64_t hi;
        r = _mul128(a, b, &hi);
        return hi != (r >> 63);
#endif
    }

    std::int64_t v_ = 0;
};

// a // b (no C++ operator spells it).
SNAKEHEAD_INLINE Int floordiv(Int a, Int b)
{
    if (b.value() == 0) [[unlikely]]
        fault_zero_division();
    if (b.value() == -1)
        return -a;
    std::int64_t q = a.value() / b.value();
    return ((a.value() % b.value() != 0) && ((a.value() < 0) != (b.value() < 0))) ? q - 1 : q;
}

// a ** n for a constant n >= 0 (the only int power the compiler allows: CPython's result
// is a float for a negative n). Squares only while a higher bit needs them, so an overflow
// of a square means the result overflows too.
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
// which an int expression cannot hold: a ValueError fault (0 ** -n is CPython's own
// ZeroDivisionError). Overflow faults as ipow's does.
SNAKEHEAD_INLINE Int ipow(Int a, Int n)
{
    if (n.value() < 0) [[unlikely]] {
        if (a.value() == 0)
            fault(FaultKind::ZeroDivisionError, "0.0 cannot be raised to a negative power");
        fault(FaultKind::ValueError, "an int to a negative power (CPython gives a float)");
    }
    return ipow(a, n.value());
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

// a << n and a >> n: a negative count is a ValueError, as CPython raises; << beyond 64
// bits overflows; >> by 63 or more leaves the sign.
SNAKEHEAD_INLINE Int lshift(Int a, Int n)
{
    if (n.value() < 0) [[unlikely]]
        fault(FaultKind::ValueError, "negative shift count");
    if (n.value() >= 64) [[unlikely]] {
        if (a.value() == 0)
            return 0;
        fault_overflow();
    }
    // (-1 << 63 is INT64_MIN, which shifts back to -1: it fits, as CPython's value does)
    // zero shifts to zero, which shifts back to it: one test for every a (with a constant
    // count, a comparison of a with two constants)
    const auto r = static_cast<std::int64_t>(static_cast<std::uint64_t>(a.value()) << n.value());
    if ((r >> n.value()) != a.value()) [[unlikely]]
        fault_overflow();
    return r;
}

// (a << n) & mask where the mask is not negative (the compiler writes it for a constant mask:
// `(x << 13) & 0xFFFFFFFF`, how Python code keeps a shift to 32 bits). The mask's bits are
// among the low 63, and those of a << n are the same whether or not the whole of it fits 64
// bits, so this is CPython's value for every a and nothing overflows; a count of 63 or more
// leaves none of them set.
SNAKEHEAD_INLINE Int lshift_masked(Int a, Int n, std::int64_t mask)
{
    if (n.value() < 0) [[unlikely]]
        fault(FaultKind::ValueError, "negative shift count");
    if (n.value() >= 63)
        return 0;
    return static_cast<std::int64_t>((static_cast<std::uint64_t>(a.value()) << n.value())
                                     & static_cast<std::uint64_t>(mask));
}

SNAKEHEAD_INLINE Int rshift(Int a, Int n)
{
    if (n.value() < 0) [[unlikely]]
        fault(FaultKind::ValueError, "negative shift count");
    if (n.value() >= 63)
        return a.value() < 0 ? -1 : 0;
    return a.value() >> n.value();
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
SNAKEHEAD_INLINE T fixed_lshift(T a, std::int64_t n)
{
    if (n < 0) [[unlikely]]
        fault(FaultKind::ValueError, "negative shift count");
    return n >= 64 ? T{0} : static_cast<T>(fixed_bits_(a) << n);
}
template <class T>
SNAKEHEAD_INLINE T fixed_rshift(T a, std::int64_t n)
{
    if (n < 0) [[unlikely]]
        fault(FaultKind::ValueError, "negative shift count");
    if constexpr (std::is_unsigned_v<T>)
        return n >= 64 ? T{0} : static_cast<T>(fixed_bits_(a) >> n);
    else
        return static_cast<T>(static_cast<std::int64_t>(a) >> (n >= 63 ? 63 : n));
}

// a // b and a % b: Python's floor, wrapped (i64's minimum // -1 is itself); a zero divisor
// is a ZeroDivisionError, as CPython raises.
template <class T>
SNAKEHEAD_INLINE T fixed_floordiv(T a, T b)
{
    if (b == 0) [[unlikely]]
        fault_zero_division();
    if constexpr (std::is_unsigned_v<T>) {
        return static_cast<T>(a / b);
    } else {
        if (b == -1)
            return fixed_neg(a);
        const std::int64_t x = a, y = b, q = x / y;
        return static_cast<T>((x % y != 0 && ((x < 0) != (y < 0))) ? q - 1 : q);
    }
}
template <class T>
SNAKEHEAD_INLINE T fixed_mod(T a, T b)
{
    if (b == 0) [[unlikely]]
        fault_zero_division();
    if constexpr (std::is_unsigned_v<T>) {
        return static_cast<T>(a % b);
    } else {
        if (b == -1)
            return T{0};
        const std::int64_t x = a, y = b, m = x % y;
        return static_cast<T>((m != 0 && ((m < 0) != (y < 0))) ? m + y : m);
    }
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
SNAKEHEAD_INLINE double truediv(Int a, Int b)
{
    if (b.value() == 0) [[unlikely]]
        fault_zero_division();
    if (detail::exact(a.value()) && detail::exact(b.value()))
        return static_cast<double>(a.value()) / static_cast<double>(b.value());
    return detail::truediv_rounded(a.value(), b.value());
}

// a / b with a u64 operand (Check.fixed_binop): the u64 itself, above 2**63 - 1 too. Named
// apart, so that an int literal never converts to std::uint64_t
SNAKEHEAD_INLINE double truediv_u64_int(std::uint64_t a, Int b)
{
    if (b.value() == 0) [[unlikely]]
        fault_zero_division();
    return detail::truediv_magnitudes(a, detail::magnitude_(b.value()), b.value() < 0);
}
SNAKEHEAD_INLINE double truediv_int_u64(Int a, std::uint64_t b)
{
    if (b == 0) [[unlikely]]
        fault_zero_division();
    return detail::truediv_magnitudes(detail::magnitude_(a.value()), b, a.value() < 0);
}
SNAKEHEAD_INLINE double truediv_u64(std::uint64_t a, std::uint64_t b)
{
    if (b == 0) [[unlikely]]
        fault_zero_division();
    return detail::truediv_magnitudes(a, b, false);
}

// a / b for floats: a zero divisor faults instead of giving inf or nan.
SNAKEHEAD_INLINE double div(double a, double b)
{
    if (b == 0.0) [[unlikely]]
        fault_float_division();
    return a / b;
}

// a % b and a // b for floats, as CPython's float_rem and float_divmod compute them.
SNAKEHEAD_INLINE double mod(double a, double b)
{
    if (b == 0.0) [[unlikely]]
        fault_float_division();
    double m = std::fmod(a, b);
    if (m != 0.0) {
        if ((b < 0.0) != (m < 0.0))
            m += b;
    } else {
        m = std::copysign(0.0, b);
    }
    return m;
}

SNAKEHEAD_INLINE double floordiv(double a, double b)
{
    if (b == 0.0) [[unlikely]]
        fault_float_division();
    double m = std::fmod(a, b);
    double d = (a - m) / b;
    if (m != 0.0 && (b < 0.0) != (m < 0.0))
        d -= 1.0;
    if (d != 0.0) {
        double f = std::floor(d);
        if (d - f > 0.5)
            f += 1.0;
        return f;
    }
    return std::copysign(0.0, a / b);
}

// a / b and a % b of a type parameter constrained to int and float: one name for both (not
// truediv itself, which a raw std::int64_t operand must not take as a double).
SNAKEHEAD_INLINE double param_truediv(Int a, Int b) { return truediv(a, b); }
SNAKEHEAD_INLINE double param_truediv(double a, double b) { return div(a, b); }
SNAKEHEAD_INLINE Int mod(Int a, Int b) { return a % b; }

// a ** b for floats. 0.0 to a negative power is a ZeroDivisionError and a finite result
// beyond double an OverflowError, as CPython raises. A negative base to a fractional power
// is a ValueError fault: CPython gives a complex number there, which compiled code has not.
SNAKEHEAD_INLINE double fpow(double a, double b)
{
    if (a == 0.0 && b < 0.0) [[unlikely]]
        fault(FaultKind::ZeroDivisionError, "zero to a negative power");
    if (a < 0.0 && std::isfinite(a) && std::isfinite(b) && b != std::floor(b)) [[unlikely]]
        fault(FaultKind::ValueError, "a negative number to a fractional power (CPython gives a complex number)");
    const double r = std::pow(a, b);
    if (std::isinf(r) && std::isfinite(a) && std::isfinite(b)) [[unlikely]]
        fault_overflow();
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

// -- recovery points ---------------------------------------------------------------------

// A record on the runtime's recovery stack. A fault jumps to the innermost
// record, popping it: a cleanup record runs its cleanup and calls refault(); a
// host-entry record returns "faulted" to the host. Generated code does not use
// these directly; the guards below do.
struct Recovery {
    std::jmp_buf jump;
    Recovery* outer = nullptr;
    std::uint32_t depth = 0;          // the recursion depth to go back to
    std::uint32_t script_depth = 0;   // the host entries under way, to go back to
    std::uint64_t host_calls = 0;     // the host calls under way when it was pushed
};

struct BaseException;

// FaultInfo and Context have no default member initializers: the one Context of each thread
// (below) spells out its first values, since MSVC constant-initializes a thread_local only of a
// type without them (otherwise every access checks an on-demand initialization).
struct FaultInfo {
    FaultKind kind;
    const char* message;
    void* address;   // the return address of the fault function
    // Set from a fault until a host entry catches it: a fault while it is set (in a cleanup
    // on the way out) replaces it, and the first becomes the report's context, as CPython's
    // "During handling of the above exception".
    bool pending;
    bool has_context;
    FaultKind context_kind;
    void* context_address;
};

struct Descriptor;

struct Context {
    Recovery* recovery;    // innermost record
    BaseException* raised; // the pending user exception
    FaultInfo fault;       // the fault being unwound
    std::uint32_t depth;   // calls of recursive functions under way
    std::uint32_t depth_limit;
    std::uint64_t allocations;   // objects allocated so far (host_call compares it)
    // Host functions under way, called from script code (host_call): a fault must not unwind
    // past one, since the host's frames would be jumped over (4.3); unwind() checks.
    std::uint64_t host_calls;
    // A fault a host function reported (snakehead_host_fault, snakehead/host.h): its caller raises it
    // when the host function returns, so no frame of the host is jumped over.
    bool host_fault;
    FaultKind host_fault_kind;
};
// The heap's state is the collector's (snakehead::gc): the host entries under way are its unrooted
// frames (script_depth(): 0 at an idle point, where it may run, specification 5), whether a
// finalizer runs is snakehead::gc::in_finalizer(), and the type of the object make() is building
// (5.2 A1) is snakehead::gc::constructing().

// The runtime context of the calling thread, reached without a call: the allocator's fast path
// and the recursion guard read it inline. One per thread (S1): script code runs on a
// thread under its host entries, and between them nothing is under way (depth 0), so a worker
// thread runs script code with a context of its own. Root tracers a static initializer adds
// stay on the default heap (snakehead::gc::default_heap()) and read the context of the thread that
// collects it. Defined here, constant-initialized, so that every translation unit sees its
// initializer (MSVC guards each access to an extern thread_local of class type).
inline constinit thread_local Context context = {
    .recovery = nullptr,
    .raised = nullptr,
    .fault = {FaultKind::IndexError, nullptr, nullptr, false, false, FaultKind::IndexError, nullptr},
    .depth = 0,
    .depth_limit = 1000,
    .allocations = 0,
    .host_calls = 0,
    .host_fault = false,
    .host_fault_kind = FaultKind::RuntimeError,
};
SNAKEHEAD_INLINE Context& ctx() { return context; }

inline void push_recovery(Recovery* r)
{
    Context& c = ctx();
    r->outer = c.recovery;
    r->depth = c.depth;
    r->script_depth = snakehead::gc::unrooted_frames();
    r->host_calls = c.host_calls;
    c.recovery = r;
}

// 0 at an idle point: no script code is running under a host entry.
inline std::uint32_t script_depth() { return snakehead::gc::unrooted_frames(); }

[[noreturn]] SNAKEHEAD_COLD void fault_from_host();   // the fault a host function reported

namespace detail {

// After a host call: a fault the host reported is raised here, in the generated function (this
// is inlined there), so the report names the line of the call.
SNAKEHEAD_INLINE void host_returned(Context& c)
{
    --c.host_calls;
    if (c.host_fault) [[unlikely]]
        fault_from_host();
}

[[noreturn]] SNAKEHEAD_COLD void host_allocated();   // a host function allocated without @allocates

}  // namespace detail

// Generated code calls a host function through these: while it runs, a fault in script code
// it calls must come back to a host entry the host pushed itself (a host function that can
// re-enter script code is marked @reenters and does), not jump over the host's frames; a fault
// the host reports is raised when it returns. host_call also checks that the host function
// allocated nothing on the script heap (realtime code may call it); a function marked
// @allocates, or @reenters (the script code it runs may allocate), goes through
// host_call_allocating.
template <class F, class... A>
SNAKEHEAD_INLINE decltype(auto) host_call_allocating(F&& f, A&&... a)
{
    Context& c = ctx();
    ++c.host_calls;
    if constexpr (std::is_void_v<std::invoke_result_t<F, A...>>) {
        f(std::forward<A>(a)...);
        detail::host_returned(c);
    } else {
        decltype(auto) result = f(std::forward<A>(a)...);
        detail::host_returned(c);
        return result;
    }
}

template <class F, class... A>
SNAKEHEAD_INLINE decltype(auto) host_call(F&& f, A&&... a)
{
    Context& c = ctx();
    const std::uint64_t allocations = c.allocations;
    ++c.host_calls;
    if constexpr (std::is_void_v<std::invoke_result_t<F, A...>>) {
        f(std::forward<A>(a)...);
        if (c.allocations != allocations) [[unlikely]]
            detail::host_allocated();
        detail::host_returned(c);
    } else {
        decltype(auto) result = f(std::forward<A>(a)...);
        if (c.allocations != allocations) [[unlikely]]
            detail::host_allocated();
        detail::host_returned(c);
        return result;
    }
}

// A host class's virtual method, called from script code (specification 5.2 B18) as
// `host_method_virtual([](const auto& o, auto... a) { return o->name(a...); }, receiver, args...)`:
// the call may land in a script class's override, which may fault or allocate, so it is neither
// counted nor checked for allocations; a fault the host's own implementation reported is raised
// when it returns, at the line of the call. (A non-virtual method goes through host_call, with
// the same kind of function: B17.)
template <class F, class... A>
SNAKEHEAD_INLINE decltype(auto) host_method_virtual(F&& f, A&&... a)
{
    Context& c = ctx();
    if constexpr (std::is_void_v<std::invoke_result_t<F, A...>>) {
        f(std::forward<A>(a)...);
        if (c.host_fault) [[unlikely]]
            fault_from_host();
    } else {
        decltype(auto) result = f(std::forward<A>(a)...);
        if (c.host_fault) [[unlikely]]
            fault_from_host();
        return result;
    }
}
inline void pop_recovery(Recovery* r)
{
    ctx().recovery = r->outer;
}

// The compiler declares one at the entry of each function on a recursive cycle
// (`snakehead::recursion_guard depth;`): past ctx().depth_limit nested calls it
// faults with RecursionError. A fault does not run the destructor; the recovery
// point it lands on puts the depth back instead.
class recursion_guard {
public:
    SNAKEHEAD_INLINE recursion_guard() : c_(ctx())
    {
        if (++c_.depth > c_.depth_limit) [[unlikely]]
            fault_recursion();
    }
    SNAKEHEAD_INLINE ~recursion_guard() { --c_.depth; }
    recursion_guard(const recursion_guard&) = delete;
    recursion_guard& operator=(const recursion_guard&) = delete;

private:
    Context& c_;
};

// A traceback of the fault being unwound, in CPython's form: the Python file,
// line and source from the source map (<program>.snkmap beside the executable)
// and the generated C++ line from debug information; less without them.
void fault_report(char* out, std::size_t size);

// -- objects -----------------------------------------------------------------------------

// A type id (COMPILER.md, "Runtime type information"): FNV-1a (64 bits) of the type's fully
// qualified Python name, `module.name` ("__main__.Shape", "builtins.int"). Stable across
// builds and processes; the compiler checks that no two types of a program share one.
constexpr std::uint64_t type_id_step(std::uint64_t h, const char* s)
{
    for (; *s != '\0'; ++s)
        h = (h ^ static_cast<unsigned char>(*s)) * 0x100000001b3ull;
    return h;
}
constexpr std::uint64_t type_id(const char* module, const char* name)
{
    return type_id_step((type_id_step(0xcbf29ce484222325ull, module) ^ static_cast<unsigned char>('.')) * 0x100000001b3ull, name);
}

struct TypeTable;   // a type's members by name (reflection, step 1b: null until then)

// What kind of value a type's values are: what isinstance(v, list) of an Any and
// reflection read from a descriptor. Class is a heap class (a generated, host or runtime one);
// Value a value struct (a frozen value dataclass, a value NamedTuple); Fixed a fixed-width type.
enum class Kind : std::uint8_t {
    None, Bool, Int, Float, Str, Fixed, Enum, Class, Value, List, Dict, Set, Tuple, Type, Function, Any
};

// A descriptor's flags. Unset is the answer that is never wrong: reflection faults on a
// question only a set flag would let it answer.
struct DescFlags {
    // the member table lists every non-dunder attribute CPython would find on its instances
    static constexpr std::uint16_t closed = 1 << 0;
    // a host or engine class, or one deriving from one
    static constexpr std::uint16_t host = 1 << 1;
    // every field is assigned before self can be seen
    static constexpr std::uint16_t complete = 1 << 2;
};

// Every heap object derives from Object: the collector's header (its type: snakehead::gc::Object), in
// namespace snakehead, so that a call in generated code finds the runtime's functions for a heap
// class by argument-dependent lookup.
struct Object : snakehead::gc::Object {};

// The tracer a trace function marks with, and the functions a descriptor names: a trace
// function, which the collector calls, and a finalizer.
using Tracer = snakehead::gc::Tracer;
using GcType = snakehead::gc::Type;   // what the collector knows of a type (a heap class's gc_type)
using TraceFn = snakehead::gc::TraceFn;
using FinalizeFn = void (*)(Object*) noexcept;

// Snakehead's runtime type information about a type (C++ RTTI is off, SPEC.md 6): its names, its
// id, and its ancestors as a display, so that a subtype test is two comparisons (is_subtype).
// The collector does not read it: a heap type's descriptor sits behind its snakehead::gc::Type's
// extension pointer, which is what makes the type visible to script code (an object of a type
// whose extension pointer is null is one script code never receives). The two are linked both
// ways: a heap class has `static const snakehead::GcType gc_type` (size, trace, finalizer, rescan;
// extension: &descriptor), which an object's header points to, and `static const
// snakehead::Descriptor descriptor` (type: &gc_type), which isinstance(), type(x) and an Any's tag
// use. The descriptors of what is no heap object (int, None, a value struct) have no type. The
// type id is the descriptor's: Snakehead leaves the GcType's own id at 0.
//
// An aggregate, built from the fields in this order (generated code writes them positionally);
// those after `base` have defaults, so a descriptor of a root type may leave them out (its
// module then reads as unknown, its id as 0, its kind as Class). A type with a base must give
// its depth and display: snakehead::describe<T, Ancestors...> does for a host class, the compiler
// for a generated one. Every descriptor is a constant (no initialization at run time): those of
// value structs and Enums too, which the compiler generates (N10).
struct Descriptor {
    const char* name;   // as an uncaught exception of it is reported ("inventory.StockError")
    const Descriptor* base;
    const snakehead::gc::Type* type = nullptr;   // the collector's type of its objects (null: no heap type)
    const char* module = nullptr;   // __module__: "__main__", "inventory", "builtins"
    std::uint64_t id = 0;           // type_id(module, __name__): a protocol table's key
    Kind kind = Kind::Class;        // an Enum's prints as <enum 'Color'>, as CPython prints it
    std::uint16_t flags = 0;        // DescFlags
    // where the snakehead::Object part sits in the C++ object: after the vtable pointer in a class
    // with virtual functions (detail::object_offset<T>), 0 otherwise and for what is no object
    std::uint32_t object_offset = 0;
    std::uint32_t depth = 0;        // the number of its ancestors (0: a root)
    // its ancestors, root first: display[i] is the one of depth i, for i < depth
    const Descriptor* const* display = nullptr;
    const TypeTable* members = nullptr;   // its members by name (step 1b; null: none yet)
};

namespace detail {
// An object reached script code whose type script code cannot see (its snakehead::gc::Type's
// extension pointer is null: an engine type no binding exposes), or whose descriptor names
// another type: stops the program (debug builds check it in descriptor_of).
[[noreturn]] SNAKEHEAD_COLD void unseen_type(const snakehead::gc::Type* t);
}  // namespace detail

// The descriptor of an object: behind its type's extension pointer. Every RTTI read of an
// object (isinstance(), type(x), boxing into Any, a fault's message) goes through it, so it is
// where debug builds check that script code may see the object.
SNAKEHEAD_INLINE const Descriptor* descriptor_of(const Object* o)
{
    const snakehead::gc::Type* t = o->type;
    const auto* d = static_cast<const Descriptor*>(t->extension);
#if defined(SNAKEHEAD_DEBUG)
    if (d == nullptr || d->type != t) [[unlikely]]
        detail::unseen_type(t);
#endif
    return d;
}

// The collector's finalizer of a type whose objects own something outside the heap: F, which
// takes a snakehead::Object (a host class's finalize). snakehead::heap_type<T, F> names it.
template <FinalizeFn F>
void finalize_with(snakehead::gc::Object* o) noexcept
{
    F(static_cast<Object*>(o));
}

// The display of a type whose ancestors are A..., root first: what a descriptor's `display`
// points to (snakehead::ancestors<Base, Mid>).
template <class... A>
inline constexpr const Descriptor* ancestors[] = {&A::descriptor...};

namespace detail {
// A descriptor names a base but has no display (written without describe<T, Ancestors...>):
// stops the program (debug builds check it in is_subtype).
[[noreturn]] SNAKEHEAD_COLD void descriptor_without_display(const Descriptor* d);
}  // namespace detail

// Whether type d is c or derives from it: constant time, through d's display.
SNAKEHEAD_INLINE bool is_subtype(const Descriptor* d, const Descriptor* c)
{
#if defined(SNAKEHEAD_DEBUG)
    if (d->base != nullptr && d->depth == 0) [[unlikely]]
        detail::descriptor_without_display(d);
#endif
    return d == c || (c->depth < d->depth && d->display[c->depth] == c);
}

// __name__ (and __qualname__: classes do not nest) of a type: its name after the module's.
constexpr const char* type_short_name(const Descriptor* d)
{
    const char* n = d->name;
    for (const char* p = d->name; *p != '\0'; ++p)
        if (*p == '.')
            n = p + 1;
    return n;
}
// of an object's type, as its header holds it (`type` in a generated method): its descriptor's
inline const char* type_short_name(const snakehead::gc::Type* t) { return type_short_name(static_cast<const Descriptor*>(t->extension)); }
// The tag of a dataclass's second constructor, which only sets its fields: the one a dataclass
// deriving from it calls for its base (whose own constructor would run __post_init__ too early).
struct fields_init_t {
    explicit fields_init_t() = default;
};
inline constexpr fields_init_t fields_init{};

// What the collector reported as a status, as the program's end or a fault: running out of
// memory is a MemoryError fault; a finalizer's misuse, a header in the wrong place and a missed
// mark (test mode) stop the program.
[[noreturn]] SNAKEHEAD_COLD void gc_failed(snakehead::gc::Status status);
// make<T> found T's Object part elsewhere than detail::object_offset<T>: stops the program.
[[noreturn]] SNAKEHEAD_COLD void object_layout_fatal();
// A finalizer did what it may not (debug builds): stops the program.
[[noreturn]] SNAKEHEAD_COLD void finalizer_misuse(const char* what);

// A zeroed cell of the heap (specification 5.2 A1), counted (host_call compares the count).
// Inline: for make<T> the size is a constant, so the collector's fast path chooses the class at
// compile time.
SNAKEHEAD_INLINE void* allocate(snakehead::gc::Heap& heap, std::size_t bytes)
{
    void* p;
    const snakehead::gc::Status status = snakehead::gc::allocate(heap, bytes, &p);
    if (status != snakehead::gc::Status::ok) [[unlikely]]
        gc_failed(status);
    ctx().allocations += 1;
    return p;
}
// (on the current heap: a caller making an object reaches it once and passes it on)
SNAKEHEAD_INLINE void* allocate(std::size_t bytes) { return allocate(snakehead::gc::current_heap(), bytes); }

namespace detail {

// Where a T keeps its Object part: after the vtable pointer when T has virtual functions
// (Object itself has none), at the start otherwise. The collector checks that no other layout
// occurs, and make<T> that the constructed object agrees.
template <class T>
inline constexpr std::size_t object_offset = std::is_polymorphic_v<T> ? sizeof(void*) : 0;

}  // namespace detail

// Where a T keeps its Object part, as its descriptor's object_offset holds it (generated
// descriptors write snakehead::object_offset_of<C>).
template <class T>
inline constexpr std::uint32_t object_offset_of = static_cast<std::uint32_t>(detail::object_offset<T>);

namespace detail {

// The descriptor of one of the runtime's own heap types (a list's storage, an iterator, a
// function object): its name, its collector type, its kind and where its Object part sits.
template <class T>
constexpr Descriptor runtime_descriptor(const char* name, Kind kind = Kind::Class)
{
    return Descriptor{name, nullptr, &T::gc_type, nullptr, 0, kind, 0, object_offset_of<T>};
}

// A zeroed cell for a T with its type written in, before any constructor runs (5.2 A1): the
// Object part T's construction will make.
template <class T>
SNAKEHEAD_INLINE Object* typed_cell(void* p)
{
    const snakehead::gc::Type* d = &T::gc_type;
    char* at = static_cast<char*>(p) + object_offset<T>;
    std::memcpy(at, &d, sizeof d);
    return reinterpret_cast<Object*>(at);
}

// Builds a T in the cell typed_cell prepared: Object's constructor takes the type from the
// collector (snakehead::gc::constructing()); the outer value is restored after, since a base class's
// constructor argument may have made another object before T's Object part was built.
template <class T, class... Args>
SNAKEHEAD_INLINE T* construct_typed(snakehead::gc::Heap& heap, void* p, Args&&... args)
{
    const snakehead::gc::Type* outer = snakehead::gc::constructing(heap);
    snakehead::gc::set_constructing(heap, &T::gc_type);
#if defined(SNAKEHEAD_POISON_FRAMES)
    // (tests only, see stack<T>::make) default-initialised, not value-initialised, which would
    // zero what the frame's ones are there to show: GCC (-flifetime-dse) keeps no zeroing past
    // the constructor of a base class
    T* o;
    if constexpr (sizeof...(Args) == 0)
        o = ::new (p) T;
    else
        o = ::new (p) T(std::forward<Args>(args)...);
#else
    T* o = ::new (p) T(std::forward<Args>(args)...);
#endif
    snakehead::gc::set_constructing(heap, outer);
    return o;
}
template <class T, class... Args>
SNAKEHEAD_INLINE T* construct_typed(void* p, Args&&... args)
{
    return construct_typed<T>(snakehead::gc::current_heap(), p, std::forward<Args>(args)...);
}

// The collector records a new object (rescans, finalizers, grey during a mark): a failure is
// the program's end (gc_failed).
SNAKEHEAD_INLINE void adopt(snakehead::gc::Heap& heap, void* p, Object* o)
{
    const snakehead::gc::Status status = snakehead::gc::adopt(heap, p, o);
    if (status != snakehead::gc::Status::ok) [[unlikely]]
        gc_failed(status);
}
SNAKEHEAD_INLINE void adopt(void* p, Object* o) { adopt(snakehead::gc::current_heap(), p, o); }

}  // namespace detail


namespace detail {

// A class whose __init__ runs as the member init_ (two-phase construction, specification 4.2):
// every script class with an __init__, its own, inherited or generated.
template <class T>
concept has_init = requires { &T::init_; };

}  // namespace detail

// An object of a class with an __init__, allocated but not initialised yet: what make<T>()
// gives for such a class. Only snakehead::init takes it, which runs the __init__ and gives the T*,
// so host code cannot use an object whose __init__ never ran (snakehead::make<T>() alone does not
// convert to a T*).
template <class T>
struct unbuilt {
    T* object;
};

// `T(args...)` on the script heap; for a class with an __init__ (detail::has_init), the object
// before it runs, which snakehead::init(snakehead::make<T>(), args...) then initialises.
//
// The object is complete for the collector before its constructor runs (specification 5.2
// A1): a zeroed cell with its type, recorded for rescans and finalizers and born grey during a
// mark. A fault inside the constructor leaves it so; unreached, the next collection finalizes
// and frees it like any other object.
//
// The collector sees the zeroed cell only because adopt() may call out-of-line code with it, so
// the cell has escaped before placement new and the compiler keeps the zeroing; C++ itself
// gives the storage no value once a constructor starts (stack<T>::make).
// So every member the program or the collector reads zeroes itself: the set and order words,
// and every field of a script class (its own initializer, {}).
template <class T, class... Args>
std::conditional_t<detail::has_init<T>, unbuilt<T>, T*> make(Args&&... args)
{
    static_assert(!detail::has_init<T> || sizeof...(Args) == 0,
                  "a class with an __init__ is made in two phases: snakehead::init(snakehead::make<T>(), args...)");
    snakehead::gc::Heap& heap = snakehead::gc::current_heap();
    void* p = allocate(heap, sizeof(T));
    Object* base = detail::typed_cell<T>(p);
    detail::adopt(heap, p, base);
    T* o = detail::construct_typed<T>(heap, p, std::forward<Args>(args)...);
    if (static_cast<Object*>(o) != base) [[unlikely]]
        object_layout_fatal();
    if constexpr (detail::has_init<T>)
        return unbuilt<T>{o};
    else
        return o;
}

// -- the collector -----------------------------------------------------------------------
//
// the engine's (snakehead::gc): incremental, non-moving mark-and-sweep. It runs only at an idle point
// (script depth 0, no compiled frame live), so the C++ stack is never scanned: what the host
// holds goes through a Handle or a root tracer.

// trace(t, value): mark the heap objects a value refers to. Numbers and enums refer to none;
// a type with a trace_fields(Tracer&) member traces through it (handles: the object they
// point to; generated classes, closures and generators: their fields).
template <class T>
    requires(std::is_arithmetic_v<T> || std::is_enum_v<T>)
void trace(Tracer&, const T&)
{
}
template <class T>
    requires requires(const T& x, Tracer& t) { x.trace_fields(t); }
void trace(Tracer& t, const T& x)
{
    x.trace_fields(t);
}
template <class T>
void trace(Tracer& t, T* const& p)
{
    if constexpr (std::is_base_of_v<Object, T>)
        t.mark(p);
}
// a member<T> (the collector's Ref<T>): the object it refers to
template <class T>
void trace(Tracer& t, const snakehead::gc::Ref<T>& r)
{
    r.trace(t);
}
template <class R, class... A>
void trace(Tracer&, R (*const&)(A...))
{
}
inline void trace(Tracer&, std::nullptr_t) {}
inline void trace(Tracer&, const char*) {}   // a C string (a literal on its way into a str)
template <std::size_t N>
void trace(Tracer&, const char (&)[N])
{
}
inline void trace(Tracer&, const Int&) {}
inline void trace(Tracer&, const std::monostate&) {}

// None where C++ needs a type: a generator's send or return type when it is None.
struct NoneType {
    friend constexpr bool operator==(NoneType, NoneType) { return true; }
};
inline void trace(Tracer&, const NoneType&) {}
// The held alternative, by index rather than std::visit with a lambda: clang 18 with
// libstdc++ 13 (Ubuntu 24.04) crashes in its ASTReader, generating std::__do_visit, compiling
// a module that instantiates trace() of a variant the modules it imports instantiate too, as
// a generic class's Optional field does (tests/cases/std_itertools.py: itertools.compress's `s`).
template <class... Ts, std::size_t... I>
void trace_alternatives(Tracer& t, const std::variant<Ts...>& v, std::index_sequence<I...>)
{
    ((v.index() == I ? trace(t, *std::get_if<I>(&v)) : void()), ...);
}
template <class... Ts>
void trace(Tracer& t, const std::variant<Ts...>& v)
{
    trace_alternatives(t, v, std::index_sequence_for<Ts...>{});
}
template <class... Ts>
void trace(Tracer& t, const std::tuple<Ts...>& v)
{
    std::apply([&](const auto&... x) { (trace(t, x), ...); }, v);
}
template <class A, class B>
void trace(Tracer& t, const std::pair<A, B>& v)
{
    trace(t, v.first);
    trace(t, v.second);
}

// A descriptor's trace and finalize functions.
template <class T>
void trace_object(snakehead::gc::Object* o, Tracer& t) noexcept
{
    static_cast<T*>(o)->trace_fields(t);
}
template <class T>
void finalize_object(Object* o) noexcept
{
    static_cast<T*>(o)->~T();
}
// The trace in pieces of a type that declares trace_from (snakehead::gc::TraceRangeFn): a list.
template <class T>
std::size_t trace_range_object(snakehead::gc::Object* o, Tracer& t, std::size_t from, std::uint64_t max_marks) noexcept
{
    return static_cast<T*>(o)->trace_from(t, from, max_marks);
}

// A heap class's type for the collector (its `gc_type`): its size, its trace function when it
// declares trace_fields (which snakehead stubgen generates), so that neither can be forgotten, its
// finalizer F (null: none), whether it is rescanned, and its descriptor as the extension
// pointer, which makes it visible to script code; with a trace_from member (a list), it is
// also traced in pieces (snakehead::gc::Type::trace_range). A constant: no initialization order between
// translation units. With describe(), which makes the descriptor:
//   const snakehead::GcType game::Node::gc_type = snakehead::heap_type<game::Node>();
//   const snakehead::Descriptor game::Node::descriptor = snakehead::describe<game::Node>("Node", "game");
//   const snakehead::GcType game::Sprite::gc_type = snakehead::heap_type<game::Sprite, &game::Sprite::finalize>();
//   const snakehead::Descriptor game::Sprite::descriptor = snakehead::describe<game::Sprite, game::Node>("Sprite", "game");
template <class T, FinalizeFn F = nullptr>
constexpr GcType heap_type(bool rescan = false)
{
    TraceFn trace = nullptr;
    if constexpr (requires(const T& x, Tracer& t) { x.trace_fields(t); })
        trace = &trace_object<T>;
    snakehead::gc::FinalizeFn finalize = nullptr;
    if constexpr (F != nullptr)
        finalize = &finalize_with<F>;
    snakehead::gc::TraceRangeFn range = nullptr;
    if constexpr (requires(const T& x, Tracer& t, std::size_t i, std::uint64_t m) { x.trace_from(t, i, m); })
        range = &trace_range_object<T>;
    return GcType{sizeof(T), trace, finalize, rescan, 0, &T::descriptor, range};
}

// Roots the host keeps: a Handle holds one value (an object pointer, a list...) for as long as
// it lives, in the host's own memory (never inside a heap object: use member<T> there). It is
// one of the collector's roots (snakehead::gc::Root).
template <class T>
class Handle : snakehead::gc::Root {
public:
    Handle() : Handle(T{}) {}
    Handle(T value) : value_(value)
    {
        trace_root = &trace_this;
        if (snakehead::gc::link_root(this) != snakehead::gc::Status::ok) [[unlikely]]
            finalizer_misuse("makes a Handle");
    }
    Handle(const Handle& other) : Handle(other.value_) {}
    Handle& operator=(const Handle& other)
    {
        value_ = other.value_;
        return *this;
    }
    Handle& operator=(T value)
    {
        value_ = value;
        return *this;
    }
    ~Handle() { snakehead::gc::unlink_root(this); }
    T& get() { return value_; }
    const T& get() const { return value_; }

private:
    static void trace_this(const snakehead::gc::Root* n, Tracer& t) noexcept { trace(t, static_cast<const Handle*>(n)->value_); }
    T value_;
};

// Many roots at once (an engine's table of nodes): fn(t, data) traces them at each collection.
using RootTracerFn = snakehead::gc::RootTracerFn;
void add_root_tracer(RootTracerFn fn, void* data);

// The write barrier (Dijkstra's insertion barrier): a reference stored into the heap while a
// mark is under way is shaded, so the mark cannot miss it. Generated code stores through it
// (`o->name = snakehead::shaded(s)`); member<T> fields and the containers' own stores shade inside.
template <class T>
SNAKEHEAD_INLINE const T& shaded(const T& v)
{
    if (snakehead::gc::marking()) [[unlikely]] {
        Tracer t;
        trace(t, v);
    }
    return v;
}

// A step of the collector's work, when no script code runs (script_depth() == 0; false, and
// nothing done, otherwise): snakehead::gc::collect_step(). Called between frames.
bool collect_step();

// A whole collection at once (a mark under way is finished first); false when script code runs.
bool collect();

// Test mode (specification 8): each step marks one object, and each mark is checked against a
// stop-the-world mark of the same heap before the sweep (stops the program if it missed one).
void gc_test_mode(bool on);

// -- container storage in the heap ---------------------------------------------------------

namespace detail {

// A block of a container's elements, a heap object of its own: its owner (a list, a dict)
// marks it and traces the elements, so it needs no trace function, and the collector frees it
// when its owner grew out of it or died. Its bytes follow this header.
struct Buffer : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
};
inline constexpr std::size_t buffer_header = 16;
void* new_buffer(std::size_t bytes);

// A container's elements, growing as std::vector does but in Buffers on the script heap: the
// collector counts them (pacing), running out of memory is a MemoryError fault, and the owner
// needs no finalizer. Growing allocates the new block first, so a fault leaves it unchanged;
// the old block stays valid until the next collection (a reference into it stays readable
// while the statement that made it runs). Elements have no destructors.
template <class T>
class HeapVec {
    static_assert(std::is_trivially_destructible_v<T>, "a container element has no destructor");

public:
    HeapVec() = default;
    HeapVec(const HeapVec&) = delete;
    HeapVec& operator=(const HeapVec&) = delete;

    T* begin() { return data_; }
    T* end() { return data_ + size_; }
    const T* begin() const { return data_; }
    const T* end() const { return data_ + size_; }
    std::size_t size() const { return size_; }
    bool empty() const { return size_ == 0; }
    T& operator[](std::size_t i) { return data_[i]; }
    const T& operator[](std::size_t i) const { return data_[i]; }
    T& back() { return data_[size_ - 1]; }

    void reserve(std::size_t n)
    {
        if (n > capacity_)
            grow(n);
    }
    void push_back(const T& v)
    {
        const T copy = v;   // v may be an element: copied before a grow moves them
        if (size_ == capacity_)
            grow(size_ + 1);
        ::new (static_cast<void*>(data_ + size_)) T(copy);
        ++size_;
    }
    void pop_back() { --size_; }
    void clear() { size_ = 0; }
    T* insert(T* pos, const T& v)
    {
        const auto at = static_cast<std::size_t>(pos - data_);
        const T* one = &v;
        insert(pos, one, one + 1);
        return data_ + at;
    }
    template <class It>
    void insert(T* pos, It first, It last)
    {
        const auto at = static_cast<std::size_t>(pos - data_);
        if (overlaps(first, last)) {   // this one's own elements: copied out first
            const std::vector<T> copy(first, last);
            insert(data_ + at, copy.data(), copy.data() + copy.size());
            return;
        }
        const auto n = static_cast<std::size_t>(std::distance(first, last));
        if (n == 0)
            return;
        if (size_ + n > capacity_)
            grow(size_ + n);
        // from the top down: slots past the old end are made, the others assigned
        for (std::size_t k = size_ + n; k-- > at;) {
            const T& from = k >= at + n ? data_[k - n] : first[static_cast<std::ptrdiff_t>(k - at)];
            if (k >= size_)
                ::new (static_cast<void*>(data_ + k)) T(from);
            else
                data_[k] = from;
        }
        size_ += n;
    }
    T* erase(T* pos)
    {
        const auto at = static_cast<std::size_t>(pos - data_);
        for (std::size_t k = at; k + 1 < size_; k++)
            data_[k] = data_[k + 1];
        --size_;
        return data_ + at;
    }
    template <class Pred>
    void erase_if(Pred dead)
    {
        std::size_t kept = 0;
        for (std::size_t k = 0; k < size_; k++)
            if (!dead(data_[k])) {
                if (kept != k)
                    data_[kept] = data_[k];
                ++kept;
            }
        size_ = kept;
    }
    template <class It>
    void assign(It first, It last)
    {
        if (overlaps(first, last)) {
            const std::vector<T> copy(first, last);
            assign(copy.data(), copy.data() + copy.size());
            return;
        }
        size_ = 0;
        reserve(static_cast<std::size_t>(std::distance(first, last)));
        for (It x = first; x != last; ++x)
            ::new (static_cast<void*>(data_ + size_++)) T(*x);
    }
    void assign(std::size_t n, const T& v)
    {
        const T copy = v;
        size_ = 0;
        reserve(n);
        for (std::size_t k = 0; k < n; k++)
            ::new (static_cast<void*>(data_ + size_++)) T(copy);
    }

    void trace_buffer(Tracer& t) const { t.mark(buffer_); }

private:
    // a range of this one's own elements (they move as it grows or shifts)
    template <class It>
    bool overlaps(It first, It last) const
    {
        if constexpr (std::is_convertible_v<It, const T*>)
            return first != last && static_cast<const T*>(first) < data_ + size_ && static_cast<const T*>(last) > data_;
        else
            return false;
    }

    void grow(std::size_t need)
    {
        std::size_t capacity = capacity_ * 2 > need ? capacity_ * 2 : need;
        if (capacity < 4)
            capacity = 4;
        auto* block = static_cast<char*>(new_buffer(capacity * sizeof(T)));
        auto* data = reinterpret_cast<T*>(block + buffer_header);
        for (std::size_t k = 0; k < size_; k++)
            ::new (static_cast<void*>(data + k)) T(data_[k]);
        buffer_ = reinterpret_cast<Object*>(block);
        data_ = data;
        capacity_ = capacity;
    }
    T* data_ = nullptr;
    std::size_t size_ = 0;
    std::size_t capacity_ = 0;
    Object* buffer_ = nullptr;
};

}  // namespace detail

// The heap after the last collection: collections, live_objects, live_bytes, pages.
using HeapStats = snakehead::gc::Stats;
HeapStats heap_stats();

// An object in its function's frame: the compiler proved it does not
// outlive the function, so it takes no heap allocation. make() builds it in place, as
// snakehead::make does on the heap; a loop may build again over the last one. No destructor, so a
// fault's longjmp may skip it (specification 4.3).
template <class T>
class stack {
public:
    template <class... Args>
    std::conditional_t<detail::has_init<T>, unbuilt<T>, T*> make(Args&&... args)
    {
        static_assert(std::is_trivially_destructible_v<T>, "an object in the frame has no destructor");
        static_assert(!detail::has_init<T> || sizeof...(Args) == 0,
                      "a class with an __init__ is made in two phases: snakehead::init(x_obj.make(), args...)");
        // as snakehead::make: zeroed, its type in before the constructor runs (5.2 A1). No member
        // the program reads may rely on this zeroing, nor on the one value-initialisation (T())
        // requires: GCC (-flifetime-dse) takes the storage as indeterminate once a constructor
        // starts, and GCC 15 dropped both past a base class's user-provided constructor, under
        // a class with none of its own. Such a member zeroes itself (its
        // own initializer).
        // SNAKEHEAD_POISON_FRAMES (tests only: corpus_test.py --poison-frames) fills all but the
        // Object part with ones instead, so that a read relying on the zeroing shows on clang
        // too; the empty asm keeps GCC from dropping the fill as it drops the zeroing. No
        // collection runs while a compiled frame is live, so none sees the ones.
#if defined(SNAKEHEAD_POISON_FRAMES)
        std::memset(storage_, 0xff, sizeof storage_);
        std::memset(storage_ + detail::object_offset<T>, 0, sizeof(Object));
        asm volatile("" : : "r"(storage_) : "memory");
#else
        std::memset(storage_, 0, sizeof storage_);
#endif
        detail::typed_cell<T>(storage_);
        T* o = detail::construct_typed<T>(static_cast<void*>(storage_), std::forward<Args>(args)...);
        if constexpr (detail::has_init<T>)
            return unbuilt<T>{o};
        else
            return o;
    }

private:
    alignas(T) unsigned char storage_[sizeof(T)];
};

// A u64 read as an int, where an int is needed (u64 arithmetic, comparisons and printing keep
// the u64): one above 2**63 - 1 does not fit in today's 64-bit int, an OverflowError fault
// where it is read, until int has arbitrary precision (specification 3.3).
SNAKEHEAD_INLINE std::int64_t widen_u64(std::uint64_t v)
{
    if (v > 0x7fffffffffffffffULL) [[unlikely]]
        fault(FaultKind::OverflowError, "a u64 value above 2**63 - 1 does not fit in an int");
    return static_cast<std::int64_t>(v);
}

// Two-phase construction (specification 4.2): an object of a class with an
// __init__, allocated by make<T>(), then its init_ runs; the caller checks snakehead::raised()
// after, as for any call.
template <class T, class... A>
SNAKEHEAD_INLINE T* init(unbuilt<T> u, A&&... args)
{
    u.object->init_(std::forward<A>(args)...);
    return u.object;
}

// -- function values ----------------------------------------------------------------------
//
// A Callable is a snakehead::fn<R(A...)>: one pointer to a heap object that holds the callable
// (a closure's struct of captured values, or a function's address) and calls it through a
// virtual function. Unlike std::function it has no destructor, so a fault's longjmp may skip
// a local holding one (specification 4.3), and the collector sees what it holds.

template <class R, class... A>
struct FnObject : Object {
    virtual R call(A... a) = 0;
};

template <class F, class R, class... A>
struct FnImpl final : FnObject<R, A...> {
    static const GcType gc_type;
    static const Descriptor descriptor;
    F f;
    explicit FnImpl(F callable) : f(callable) {}
    R call(A... a) override { return f(a...); }
    void trace_fields(Tracer& t) const { trace(t, f); }
};

// outside the class: FnImpl is complete only after its definition (MSVC insists)
template <class F, class R, class... A>
const GcType FnImpl<F, R, A...>::gc_type = heap_type<FnImpl<F, R, A...>>();
template <class F, class R, class... A>
const Descriptor FnImpl<F, R, A...>::descriptor = detail::runtime_descriptor<FnImpl<F, R, A...>>("function", Kind::Function);

// A local variable a closure shares with its function (one that a closure assigns, by
// `nonlocal`, or reads after it changes): a heap cell, made once per call, that both refer to.
template <class T>
struct Cell final : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    T value{};
    void trace_fields(Tracer& t) const { trace(t, value); }
};

template <class T>
const GcType Cell<T>::gc_type = heap_type<Cell<T>>();
template <class T>
const Descriptor Cell<T>::descriptor = detail::runtime_descriptor<Cell<T>>("cell");

// obj.method as a value: the object, read when the value is made, and the method, called
// through its pointer (virtually, as Python looks it up on the object). A frozen value
// dataclass is copied.
template <class T, class R, class... A>
struct BoundMethod {
    T* self;
    R (T::*method)(A...);
    R operator()(A... a) const { return (self->*method)(a...); }
    void trace_fields(Tracer& t) const { trace(t, self); }
};

template <class T, class R, class... A>
struct BoundValueMethod {
    T self;
    R (T::*method)(A...) const;
    R operator()(A... a) const { return (self.*method)(a...); }
    void trace_fields(Tracer& t) const { trace(t, self); }
};

template <class O, class T, class R, class... A>
BoundMethod<T, R, A...> bind_method(O* self, R (T::*method)(A...))
{
    return {self, method};
}

template <class T, class R, class... A>
BoundValueMethod<T, R, A...> bind_method(const T& self, R (T::*method)(A...) const)
{
    return {self, method};
}

// A union value narrowed to some of its members (by isinstance() or `is None`) as the union of
// those members: the member it holds, which a narrowing proved is among them.
template <class T, class V>
struct variant_has;
template <class T, class... Ts>
struct variant_has<T, std::variant<Ts...>> : std::bool_constant<(std::is_same_v<T, Ts> || ...)> {};

template <class Target, class... Ts>
Target union_cast(const std::variant<Ts...>& v)
{
    return std::visit([](const auto& x) -> Target {
        using X = std::decay_t<decltype(x)>;
        if constexpr (variant_has<X, Target>::value)
            return Target{std::in_place_type<X>, x};
        else
            fault(FaultKind::TypeError, "a union holds a member its narrowing ruled out");
    }, v);
}

// A field narrowed by isinstance(): the member it holds, read again where it is used. A call
// since the test may have stored another member (Python's typing does not see it): a fault.
template <std::size_t K, class... Ts>
SNAKEHEAD_INLINE const auto& narrowed_member(const std::variant<Ts...>& v)
{
    if (v.index() != K) [[unlikely]]
        fault(FaultKind::TypeError, "a field narrowed by isinstance() holds another type where it is read");
    return *std::get_if<K>(&v);
}

// The result of an overloaded function's implementation (its own, wider type) as what the
// overload called gives: one member of its union, or its object where it may be None. The
// implementation returning another is a fault (CPython's typing does not check it either).
template <std::size_t K, class... Ts>
SNAKEHEAD_INLINE auto overload_member(std::variant<Ts...> v)
{
    if (v.index() != K) [[unlikely]]
        fault(FaultKind::TypeError, "an overloaded function's implementation returned another type than its overload gives");
    return std::move(*std::get_if<K>(&v));
}
template <class T>
SNAKEHEAD_INLINE T* overload_not_none(T* p)
{
    if (p == nullptr) [[unlikely]]
        fault(FaultKind::TypeError, "an overloaded function's implementation returned None where its overload gives an object");
    return p;
}

template <class Sig>
class fn;

template <class R, class... A>
class fn<R(A...)> {
public:
    fn() = default;
    // None (a `Callable[...] | None`): no function
    fn(std::nullptr_t) {}
    friend bool operator==(const fn& f, std::nullptr_t) { return f.o_ == nullptr; }
    friend bool operator!=(const fn& f, std::nullptr_t) { return f.o_ != nullptr; }
    // from a closure's struct or a function: a new heap object holding it
    template <class F, class = std::enable_if_t<!std::is_same_v<std::decay_t<F>, fn> &&
                                                std::is_invocable_r_v<R, std::decay_t<F>&, A...>>>
    fn(F f) : o_(make<FnImpl<std::decay_t<F>, R, A...>>(f))
    {
    }
    R operator()(A... a) const { return o_->call(a...); }
    void trace_fields(Tracer& t) const { t.mark(o_); }

private:
    FnObject<R, A...>* o_ = nullptr;
};

// isinstance(o, d) of an object (not null).
SNAKEHEAD_INLINE bool is_instance(const Object* o, const Descriptor* d) { return is_subtype(descriptor_of(o), d); }

// -- runtime type information for host code (COMPILER.md, "Runtime type information") ---
//
// For a pointer to any heap object (a host class's, a generated class's, an exception):
//   snakehead::is<T>(p)       p is not null and its type is T or derives from T
//   snakehead::as<T>(p)       p as a T*, or null when it is not one (a checked static_cast)
//   snakehead::type_of(p)     its descriptor (Snakehead's type object); &none_type for null
//   snakehead::type_name(p)   its type's __name__ ("Mover")
// T is a class with a `static const snakehead::Descriptor descriptor`.

template <class T>
SNAKEHEAD_INLINE bool is(const Object* o)
{
    return o != nullptr && is_subtype(descriptor_of(o), &T::descriptor);
}

template <class T, class U>
SNAKEHEAD_INLINE T* as(U* o)
{
    return is<T>(o) ? static_cast<T*>(o) : nullptr;
}

// The built-in types that are not heap classes of their own (type(3), type(None)...): their
// descriptors, for type(x) and its names. Never the type of an object.
extern const Descriptor none_type, int_type, float_type, bool_type, list_type, dict_type, set_type, tuple_type;

SNAKEHEAD_INLINE const Descriptor* type_of(const Object* o) { return o != nullptr ? descriptor_of(o) : &none_type; }
inline const char* type_name(const Object* o) { return type_short_name(type_of(o)); }

namespace detail {
[[noreturn]] SNAKEHEAD_COLD void narrowed_fault(const Object* o, const Descriptor* to, const char* attr);
// CPython's AttributeError for field attr of o, reported at the caller of the generated method
// that calls this (a dataclass's, not inlined: CPython's traceback ends at its caller).
[[noreturn]] SNAKEHEAD_COLD void unset_fault_in_caller(const Object* o, const char* attr);
}  // namespace detail

// A field narrowed by isinstance() to T, read again where it is used: a call since the test may
// have stored another object (Python's typing does not see it): a TypeError fault.
template <class T, class U>
SNAKEHEAD_INLINE T* narrowed_as(U* o)
{
    if (!is<T>(o)) [[unlikely]]
        detail::narrowed_fault(o, &T::descriptor, nullptr);
    return static_cast<T*>(o);
}

// getattr(o, "attr") / setattr of an attribute only a subclass T has: o as a T, or CPython's
// AttributeError ('Base' object has no attribute 'attr') as a fault.
template <class T, class U>
SNAKEHEAD_INLINE T* attr_as(U* o, const char* attr)
{
    if (!is<T>(o)) [[unlikely]]
        detail::narrowed_fault(o, &T::descriptor, attr);
    return static_cast<T*>(o);
}

// A field that may be read before it is set: assigned after
// super().__init__(), whose __init__ lets self be seen, or after a return. It has a bit in its
// class's fields_set_ that a write sets: a std::uint64_t, or an array of them where the class has
// more than 64 such fields (bit i is word i / 64's bit i % 64). get_field reads field m of o, or,
// not set yet, faults with CPython's AttributeError ('Child' object has no attribute 'x');
// inlined where the field is read, so the fault is reported there.
namespace detail {
template <class B>
SNAKEHEAD_INLINE std::uint64_t& set_word(B& bits, int bit)
{
    if constexpr (std::is_array_v<B>)
        return bits[bit >> 6];
    else
        return bits;
}
template <class B>
SNAKEHEAD_INLINE std::uint64_t set_word(const B& bits, int bit)
{
    if constexpr (std::is_array_v<B>)
        return bits[bit >> 6];
    else
        return bits;
}
SNAKEHEAD_INLINE constexpr std::uint64_t set_mask(int bit) { return std::uint64_t(1) << (bit & 63); }
// whether a field's set bit or else its default bit (a class default,
// `words` words on) is set: the set bit first, so a set field's read costs what it does without
// defaults, and the default word is read only where the field is not set
template <class B>
SNAKEHEAD_INLINE bool readable(const B& bits, int bit, int words)
{
    if ((set_word(bits, bit) & set_mask(bit)) != 0) [[likely]]
        return true;
    return (set_word(bits, bit + 64 * words) & set_mask(bit)) != 0;
}
}  // namespace detail
template <class O, class C, class B, class T>
SNAKEHEAD_INLINE decltype(auto) get_field(O* o, T C::* m, B C::* bits, int bit, const char* attr)
{
    if ((detail::set_word(o->*bits, bit) & detail::set_mask(bit)) == 0) [[unlikely]]
        detail::narrowed_fault(o, nullptr, attr);
    return (o->*m);
}
// require_set: true where such a field of o is set, else CPython's AttributeError as a fault:
// a dataclass's generated methods test their fields first, in CPython's order of reads.
// CPython's generated methods have no lines of the
// program, so its traceback ends at their caller: the method is not inlined, and the fault is
// reported where it was called.
template <class O, class C, class B>
SNAKEHEAD_INLINE bool require_set(const O* o, B C::* bits, int bit, const char* attr)
{
    if ((detail::set_word(o->*bits, bit) & detail::set_mask(bit)) == 0) [[unlikely]]
        detail::unset_fault_in_caller(o, attr);
    return true;
}
// require_readable: the same for a field that may have a class default (either bit).
template <class O, class C, class B>
SNAKEHEAD_INLINE bool require_readable(const O* o, B C::* bits, int bit, int words, const char* attr)
{
    if (!detail::readable(o->*bits, bit, words)) [[unlikely]]
        detail::unset_fault_in_caller(o, attr);
    return true;
}
// field_is_set: hasattr(o, "x") of such a field (item 6).
template <class O, class C, class B>
SNAKEHEAD_INLINE bool field_is_set(O* o, B C::* bits, int bit)
{
    return (detail::set_word(o->*bits, bit) & detail::set_mask(bit)) != 0;
}

// The order in which an object's fields were first assigned (decision
// 2), which vars() lists them in, as CPython's __dict__ holds them: kept by an object of a class
// with set bits (or below one) in the topmost such class's fields_order_. words[0] counts the
// stamps given; words[1 + i] is field i's (its place in the layout, counted from the topmost
// class), 0 while it has none. The first write of a field stamps it; a later one leaves it.
SNAKEHEAD_INLINE void order_mark(std::uint16_t* words, int i)
{
    if (words[1 + i] == 0)
        words[1 + i] = ++words[0];
}
// The words zero themselves ({}): an object's storage zeroed before its constructor runs (make,
// stack<T>::make) is not its value in C++, and GCC (-flifetime-dse) drops that memset of a frame
// object whose class has a constructor.
template <int N>
struct FieldOrder {
    std::uint16_t words[N + 1]{};
    SNAKEHEAD_INLINE void mark(int i) { order_mark(words, i); }
    template <std::size_t K>
    SNAKEHEAD_INLINE void mark_each(const int (&is)[K])
    {
        for (int i : is)
            mark(i);
    }
};
// stamp_field: field f to assign, its first write stamped in the object's order (a field
// without a set bit, written by an __init__).
template <class T, int N>
SNAKEHEAD_INLINE T& stamp_field(T& f, FieldOrder<N>& order, int i)
{
    order.mark(i);
    return f;
}

// set_field: field m of o to assign, recorded as set (and, given the object's order, stamped).
template <class O, class C, class B, class T>
SNAKEHEAD_INLINE T& set_field(O* o, T C::* m, B C::* bits, int bit)
{
    detail::set_word(o->*bits, bit) |= detail::set_mask(bit);
    return o->*m;
}
template <class O, class C, class B, class T, class D, int N>
SNAKEHEAD_INLINE T& set_field(O* o, T C::* m, B C::* bits, int bit, FieldOrder<N> D::* order, int i)
{
    detail::set_word(o->*bits, bit) |= detail::set_mask(bit);
    (o->*order).mark(i);
    return o->*m;
}

// A field with a set bit that some class gives a class default (a dataclass default, CPython's
// class attribute): the object also has a default bit for it, `words` words
// after its set bit in the same array, which the C++ constructor of the object's own class sets
// (give_default) or clears (drop_default, a slots=True dataclass), storing the default in the
// member. A read finds the field where either bit is set; vars() lists it only where the set bit
// is. The set bit is tested first: a set field's read costs what it does without defaults, and
// the default word is read only where the field is not set.
template <class O, class C, class B, class T>
SNAKEHEAD_INLINE decltype(auto) get_field_d(O* o, T C::* m, B C::* bits, int bit, int words, const char* attr)
{
    if (!detail::readable(o->*bits, bit, words)) [[unlikely]]
        detail::narrowed_fault(o, nullptr, attr);
    return (o->*m);
}
// field_is_readable: hasattr(o, "x") of such a field: set, or its class gives a default.
template <class O, class C, class B>
SNAKEHEAD_INLINE bool field_is_readable(O* o, B C::* bits, int bit, int words)
{
    return detail::readable(o->*bits, bit, words);
}
// touch_field: such a field to update in place (`o.x += 1`): read as above (the default where
// it is not set), then recorded as set and stamped, as CPython's read of the class attribute
// and write of the instance's.
template <class O, class C, class B, class T>
SNAKEHEAD_INLINE T& touch_field(O* o, T C::* m, B C::* bits, int bit, int words, const char* attr)
{
    if (!detail::readable(o->*bits, bit, words)) [[unlikely]]
        detail::narrowed_fault(o, nullptr, attr);
    detail::set_word(o->*bits, bit) |= detail::set_mask(bit);
    return o->*m;
}
template <class O, class C, class B, class T, class D, int N>
SNAKEHEAD_INLINE T& touch_field(O* o, T C::* m, B C::* bits, int bit, int words, const char* attr, FieldOrder<N> D::* order, int i)
{
    T& f = touch_field(o, m, bits, bit, words, attr);
    (o->*order).mark(i);
    return f;
}
// The constructor of a class that gives field `bit` a class default, or hides its base's.
template <class B>
SNAKEHEAD_INLINE void give_default(B& bits, int bit, int words)
{
    detail::set_word(bits, bit + 64 * words) |= detail::set_mask(bit);
}
template <class B>
SNAKEHEAD_INLINE void drop_default(B& bits, int bit, int words)
{
    detail::set_word(bits, bit + 64 * words) &= ~detail::set_mask(bit);
}


// A field read through a Protocol whose attribute a bound class may leave unset
// (item 6): the word holding its set bit, the bit, and the object (for the
// fault's message), or no word where the bound class always sets it. A class gives its own
// (`n_set_bit_()`), and an erased Protocol value holds the one of the object it wraps.
// A write also stamps the field in the object's order of first assignments: `order` is the
// offset of its FieldOrder's words from the object (-1: it keeps none), `index` the field's place
// there. `defaults` is how many words after `bits` the field's default bit is, for a field some
// class gives a class default, else 0: a read finds it where either bit is
// set. 24 bytes.
struct SetBit {
    std::uint64_t* bits = nullptr;
    const Object* held = nullptr;
    std::int32_t order = -1;
    std::uint16_t index = 0;
    std::uint8_t bit = 0;
    std::uint8_t defaults = 0;
};
// The field (a pointer to it) with its bit, as the Protocol's generated `P_n_(o)` gives it.
template <class T>
struct ProtoField {
    T* field;
    SetBit set;
};
// proto_get: the field, or, not set, CPython's AttributeError as a fault; inlined where the
// Protocol's attribute is read, so the fault is reported there. Where the bound class always sets
// it, the word is a null constant and the test folds away.
template <class T>
SNAKEHEAD_INLINE T& proto_get(ProtoField<T> f, const char* attr)
{
    if (f.set.bits != nullptr && (*f.set.bits & (std::uint64_t(1) << f.set.bit)) == 0 &&
        (f.set.defaults == 0 || (f.set.bits[f.set.defaults] & (std::uint64_t(1) << f.set.bit)) == 0)) [[unlikely]]
        detail::narrowed_fault(f.set.held, nullptr, attr);
    return *f.field;
}
// proto_set: the field to assign through the Protocol, recorded as set.
template <class T>
SNAKEHEAD_INLINE T& proto_set(ProtoField<T> f)
{
    if (f.set.bits != nullptr)
        *f.set.bits |= std::uint64_t(1) << f.set.bit;
    if (f.set.order >= 0)
        order_mark(reinterpret_cast<std::uint16_t*>(const_cast<char*>(reinterpret_cast<const char*>(f.set.held)) + f.set.order), f.set.index);
    return *f.field;
}

// The types conforming to a runtime-checkable Protocol: their ids, sorted. The compiler makes
// one for each protocol an isinstance() tests, from the whole program, which it sees at once
// (closed world: a class a mod loads later is in no table).
struct ProtocolTable {
    const std::uint64_t* ids;
    std::size_t count;
};

// Whether type d conforms to the protocol of table p: a binary search of d's id.
inline bool conforms(const Descriptor* d, const ProtocolTable& p)
{
    std::size_t lo = 0, hi = p.count;
    while (lo < hi) {
        const std::size_t mid = lo + (hi - lo) / 2;
        if (p.ids[mid] < d->id)
            lo = mid + 1;
        else
            hi = mid;
    }
    return lo < p.count && p.ids[lo] == d->id;
}

// isinstance(o, P) of a runtime-checkable Protocol P: o is not null and its type conforms.
template <class U>
SNAKEHEAD_INLINE bool conforms(const U* o, const ProtocolTable& p)
{
    return o != nullptr && conforms(descriptor_of(o), p);
}

// A pointer field of a heap object; its assignment is where the collector's write barrier
// goes: the collector's Ref<T> (snakehead/gc/ref.hpp), which the engine core's references are to
// become too (one heap). Generated classes use it, and so may a host class (specification 5.2
// B3): snakehead stubgen generates the host class's trace function from its member<T> and
// member_vec<T> fields. Built from a pointer, it needs no barrier: its object is new (born grey
// while a mark is under way).
template <class T>
using member = snakehead::gc::Ref<T>;

// A field narrowed by `is not None`, read again where it is used: None by then (a call since
// the test stored it) is an AttributeError fault, as CPython's attribute access of None.
template <class T>
SNAKEHEAD_INLINE T* not_none(T* p)
{
    if (p == nullptr) [[unlikely]]
        fault(FaultKind::AttributeError, "'NoneType' object has no attribute (a field tested not None is None again)");
    return p;
}
template <class T>
SNAKEHEAD_INLINE T* not_none(const member<T>& p)
{
    return not_none(static_cast<T*>(p));
}

// The end of a match statement whose every case returns (or raises), which the C++ compiler
// cannot see: its cases after one with a guard are under `if (!matched)`.
[[noreturn]] SNAKEHEAD_INLINE void unreachable()
{
#if defined(_MSC_VER) && !defined(__clang__)
    __assume(false);
#else
    __builtin_unreachable();
#endif
}

// -- TypedDict --------------------------------------------------------------------------
// The keys a TypedDict object has, by their place in its class, in the order they were added:
// a dict's order, which its repr shows (one deleted and added again goes last). The generated
// struct holds one as its member keys_ (COMPILER.md, "Structural types").
template <std::size_t N>
struct KeyOrder {
    std::uint8_t order[N > 0 ? N : 1] = {};
    std::uint8_t count = 0;

    KeyOrder() = default;
    KeyOrder(std::initializer_list<int> keys)
    {
        for (int k : keys)
            order[count++] = static_cast<std::uint8_t>(k);
    }
    bool has(int k) const
    {
        for (int i = 0; i < count; ++i)
            if (order[i] == k)
                return true;
        return false;
    }
    void add(int k)
    {
        if (!has(k))
            order[count++] = static_cast<std::uint8_t>(k);
    }
    bool remove(int k)
    {
        for (int i = 0; i < count; ++i)
            if (order[i] == k) {
                for (int j = i + 1; j < count; ++j)
                    order[j - 1] = order[j];
                --count;
                return true;
            }
        return false;
    }
    bool same_keys(const KeyOrder& other) const
    {
        if (count != other.count)
            return false;
        for (int i = 0; i < count; ++i)
            if (!other.has(order[i]))
                return false;
        return true;
    }
};

// d["k"] of a key that is not required: the object, once it is known to have the key (a
// KeyError fault otherwise, at the caller's line).
template <class P>
SNAKEHEAD_INLINE auto key_check(const P& d, int k, const char* key)
{
    auto* o = &*d;
    if (!o->keys_.has(k)) [[unlikely]]
        fault(FaultKind::KeyError, key);
    return o;
}
// d["k"] = v of a key that is not required: the object, which has the key from now on.
template <class P>
SNAKEHEAD_INLINE auto key_add(const P& d, int k)
{
    auto* o = &*d;
    o->keys_.add(k);
    return o;
}
template <class P>
SNAKEHEAD_INLINE bool has_key(const P& d, int k)
{
    return (&*d)->keys_.has(k);
}
// del d["k"]: a KeyError fault when it does not have the key.
template <class P>
SNAKEHEAD_INLINE void del_key(const P& d, int k, const char* key)
{
    if (!(&*d)->keys_.remove(k)) [[unlikely]]
        fault(FaultKind::KeyError, key);
}
template <class P>
SNAKEHEAD_INLINE Int key_count(const P& d)
{
    return Int((&*d)->keys_.count);
}

// A vector of references into the script heap, as a field of a host class (specification
// 5.2 B3; the core's child lists, a group's members): its elements live in a block on the
// script heap (detail::HeapVec), so the collector counts them and the host class needs no
// finalizer for it. Every store shades what it stores (the write barrier). Growing allocates
// on the script heap: a host function that adds to one is declared @allocates (B7). Not
// copyable, as a field of a heap object is not.
template <class T>
class member_vec {
public:
    member_vec() = default;
    member_vec(const member_vec&) = delete;
    member_vec& operator=(const member_vec&) = delete;

    std::size_t size() const { return items_.size(); }
    bool empty() const { return items_.empty(); }
    T* operator[](std::size_t i) const { return items_[i]; }
    T* const* begin() const { return items_.begin(); }
    T* const* end() const { return items_.end(); }

    void set(std::size_t i, T* p)
    {
        items_[i] = p;
        shaded(p);
    }
    void push_back(T* p) { items_.push_back(shaded(p)); }
    void insert(std::size_t i, T* p) { items_.insert(items_.begin() + i, shaded(p)); }
    void erase(std::size_t i) { items_.erase(items_.begin() + i); }
    // The first element that is p, or -1.
    std::ptrdiff_t index_of(const T* p) const
    {
        for (std::size_t i = 0; i < items_.size(); ++i)
            if (items_[i] == p)
                return static_cast<std::ptrdiff_t>(i);
        return -1;
    }
    // Removes the first element that is p: false when there is none.
    bool remove(const T* p)
    {
        const std::ptrdiff_t i = index_of(p);
        if (i < 0)
            return false;
        erase(static_cast<std::size_t>(i));
        return true;
    }
    void clear() { items_.clear(); }

    void trace_fields(Tracer& t) const
    {
        items_.trace_buffer(t);
        for (T* p : items_)
            t.mark(p);
    }

private:
    detail::HeapVec<T*> items_;
};

// A script class deriving from a host class traces the host part first: through the host
// class's trace_fields (generated by snakehead stubgen from its member<T> and member_vec<T>
// fields), when it has one.
template <class B>
void trace_base(const B* self, Tracer& t)
{
    if constexpr (requires { self->B::trace_fields(t); })
        self->B::trace_fields(t);
}

// A host class's descriptor: its collector's type (T::gc_type, snakehead::heap_type<T>) and its
// runtime type information: its Python module (the stub's module, as scripts import it), its
// id, and its ancestors, root first, given as C++ types, from which its base, depth and display
// follow at compile time (a constant: no initialization order between translation units). Its
// kind is Class, its flags `host` (the runtime's own classes pass 0), and its Object part's
// offset T's.
template <class T, class... Ancestors>
constexpr Descriptor describe(const char* name, const char* module = nullptr, std::uint16_t flags = DescFlags::host)
{
    static_assert((std::is_base_of_v<Ancestors, T> && ...), "describe<T, Ancestors...>: T must derive from each ancestor");
    const Descriptor* base = nullptr;
    std::uint32_t depth = 0;
    const Descriptor* const* display = nullptr;
    if constexpr (sizeof...(Ancestors) > 0) {
        base = ancestors<Ancestors...>[sizeof...(Ancestors) - 1];
        depth = sizeof...(Ancestors);
        display = ancestors<Ancestors...>;
    }
    return Descriptor{name, base, &T::gc_type, module, type_id(module != nullptr ? module : "", name),
                      Kind::Class, flags, object_offset_of<T>, depth, display};
}

// -- user exceptions ---------------------------------------------------------------------

struct BaseException : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    // where it was first raised, for the report if it is never caught: the return address
    // of raise() (on WebAssembly, the generated function and wasm offset instead)
    void* raised_at = nullptr;
#if defined(__EMSCRIPTEN__)
    char raised_in[96] = {};
    char raised_offset[24] = {};
#endif
};

struct Exception : BaseException {
    static const GcType gc_type;
    static const Descriptor descriptor;
};

// Raised into a generator where it is suspended when it is closed (close_generator): it
// runs the generator's finally clauses and __exit__ calls, and only `except BaseException`
// catches it.
struct GeneratorExit : BaseException {
    static const GcType gc_type;
    static const Descriptor descriptor;
};

// next(g) and g.send(v) of a generator that has finished.
struct StopIteration : Exception {
    static const GcType gc_type;
    static const Descriptor descriptor;
};

// What a waiter gets at its suspension when the task it waits on faulted (SPEC.md 9.4 C6,
// decision D6), and when it was cancelled. Offered to scripts as the engine's
// (`from engine import TaskFailed`, their __module__); the host raises them through
// Awaitable::error. They stay defined in the runtime until the engine's binding can.
struct TaskFailed : Exception {
    static const GcType gc_type;
    static const Descriptor descriptor;
};
struct TaskCancelled : Exception {
    static const GcType gc_type;
    static const Descriptor descriptor;
};

// -- generators and coroutines (SPEC.md 7.4, 9.4 C6) --------------------------------------

// A generator: a heap object whose next(out) runs it to its next yield (true, the value in
// out) or to its end (false: finished, or an exception pending). `state` says where it
// resumes: 0 before it started, -1 when it has finished (also while it runs, so that a
// fault leaves it finished). Generated generators derive from Generator<Y, S, R> and are
// final, so a loop over one calls its next() directly.
template <class Y>
struct Iterator : Object {
    int state = 0;
    virtual bool next(Y& out) = 0;
};

// What a yield resumed by next() (nothing sent) takes: None where the send type has it (a
// union with None, `int | None`, whose default would be its first member), otherwise the
// type's zero value (the annotation excludes the None CPython would give).
template <class S>
struct NothingSent {
    static S get() { return S{}; }
};

template <class... Ts>
struct NothingSent<std::variant<Ts...>> {
    static std::variant<Ts...> get()
    {
        if constexpr ((std::is_same_v<Ts, std::monostate> || ...))
            return std::variant<Ts...>{std::in_place_type<std::monostate>};
        else
            return std::variant<Ts...>{};
    }
};

template <class S>
S nothing_sent() { return NothingSent<S>::get(); }

// A generator's send type S (what g.send(v) passes to the yield it resumes, in `sent`) and
// return type R (the value of its return, in `returned`, for `yield from` and `await`).
template <class Y, class S = NoneType, class R = NoneType>
struct Generator : Iterator<Y> {
    S sent = nothing_sent<S>();
    R returned{};

    void trace_fields(Tracer& t) const
    {
        trace(t, sent);
        trace(t, returned);
    }
};

// What a coroutine waits on: a host object whose result the coroutine reads once it is
// ready (a Future, a Task). The host sets `error` (through snakehead::shaded: a store into the
// heap) when the wait failed: it is raised at the waiter's suspension.
struct Awaitable : Object {
    BaseException* error = nullptr;

    virtual bool ready() const noexcept = 0;

    inline void trace_fields(Tracer& t) const { trace(t, error); }
};

// An `async def`: a generator that yields what it waits on to the task running it, and
// returns its result (SPEC.md 9.4 C6). The host resumes it with next(); while it waits,
// the awaitable is the value next() gave.
template <class T>
using Coroutine = Generator<Awaitable*, NoneType, T>;

// The exception is pending; its first raise is remembered (not inlined: the return address
// is the raise statement in the generated code).
SNAKEHEAD_NOINLINE void raise(BaseException* e);
inline bool raised() { return ctx().raised != nullptr; }

template <class T>
bool raised_is()
{
    BaseException* e = ctx().raised;
    return e != nullptr && is_instance(e, &T::descriptor);
}

// The pending exception, which is no longer pending (an `except` that caught it).
template <class T = BaseException>
T* take_raised()
{
    BaseException* e = ctx().raised;
    ctx().raised = nullptr;
    return static_cast<T*>(e);
}

// -- guards: the setjmp is here, not in generated code -----------------------------------
//
// A function that calls setjmp must still be running when longjmp comes back,
// which holds for these: the body runs inside them. Locals of the generated
// function are captured by reference, so they are in memory and current after
// a longjmp (C leaves only non-volatile locals of the setjmp caller itself
// indeterminate).

// try: body()  finally: cleanup()
// The cleanup runs after a normal exit, after a user exception (which stays
// pending unless the cleanup raises its own), and after a fault (which then
// goes on outward).
template <class Body, class Cleanup>
SNAKEHEAD_NOINLINE void try_finally(Body&& body, Cleanup&& cleanup)
{
    Recovery r;
    if (setjmp(r.jump) != 0) {
        cleanup();
        refault();
    }
    push_recovery(&r);
    body();
    pop_recovery(&r);
    BaseException* pending = take_raised();
    cleanup();
    if (pending != nullptr && !raised())
        raise(pending);
}

// The clauses of snakehead::try_: except<T>(handler), otherwise(body) for `else`,
// and finally(cleanup).
template <class T, class F>
struct Except {
    F handler;
};
template <class F>
struct Otherwise {
    F body;
};
template <class F>
struct Finally {
    F cleanup;
};

// except T as e: handler(e)    (except BaseException catches every user exception)
template <class T, class F>
Except<T, std::decay_t<F>> except(F&& handler)
{
    return {std::forward<F>(handler)};
}

// else: body()
template <class F>
Otherwise<std::decay_t<F>> otherwise(F&& body)
{
    return {std::forward<F>(body)};
}

// finally: cleanup()
template <class F>
Finally<std::decay_t<F>> finally(F&& cleanup)
{
    return {std::forward<F>(cleanup)};
}

namespace detail {

template <class C>
bool run_except(C&) { return false; }
template <class T, class F>
bool run_except(Except<T, F>& clause)
{
    if (!raised_is<T>())
        return false;
    clause.handler(take_raised<T>());
    return true;
}

template <class C>
void run_otherwise(C&) {}
template <class F>
void run_otherwise(Otherwise<F>& clause) { clause.body(); }

template <class C>
void run_finally(C&) {}
template <class F>
void run_finally(Finally<F>& clause) { clause.cleanup(); }

template <class C>
inline constexpr bool is_finally = false;
template <class F>
inline constexpr bool is_finally<Finally<F>> = true;

}  // namespace detail

// try: body()  except ...: ...  else: ...  finally: ...
// The body returns early after a call that raised (`if (snakehead::raised()) return;`).
// The first except clause whose type matches takes the exception; one no clause
// matches stays pending and propagates, after the finally. With a finally the
// whole statement is a cleanup region, so the cleanup also runs after a fault.
template <class Body, class... Clauses>
void try_(Body&& body, Clauses... clauses)
{
    auto statement = [&] {
        body();
        if (raised())
            (detail::run_except(clauses) || ...);
        else
            (detail::run_otherwise(clauses), ...);
    };
    if constexpr ((detail::is_finally<Clauses> || ...))
        try_finally(statement, [&] { (detail::run_finally(clauses), ...); });
    else
        statement();
}

// A generator's resumption inside a `try`/`finally`: body() runs the stretch up to
// the next yield; cleanup() (the finally) runs only if the body unwinds, by a
// fault (which then goes on outward) or by a user exception (which stays
// pending). Reaching a yield does not run it: the generator runs the finally
// itself when the try ends, or when it is closed.
template <class Body, class Cleanup>
SNAKEHEAD_NOINLINE void finally_on_unwind(Body&& body, Cleanup&& cleanup)
{
    Recovery r;
    if (setjmp(r.jump) != 0) {
        cleanup();
        refault();
    }
    push_recovery(&r);
    body();
    pop_recovery(&r);
    if (raised()) {
        BaseException* pending = take_raised();
        cleanup();
        if (!raised())
            raise(pending);
    }
}

// A generator's resumption inside a region whose body has a yield (a try, a with, or a for
// loop over a generator that closes): body() runs the region's body to its next yield and
// returns true there, or false when the body ended (normally, by return, break or continue,
// or with a user exception pending, which the generator acts on after this). cleanup() (the
// finally, __exit__, the inner generator's close()) runs here only if a fault unwinds the
// body, which then goes on outward.
template <class Body, class Cleanup>
SNAKEHEAD_NOINLINE bool cleanup_on_fault(Body&& body, Cleanup&& cleanup)
{
    Recovery r;
    if (setjmp(r.jump) != 0) {
        cleanup();
        refault();
    }
    push_recovery(&r);
    const bool yielded = body();
    pop_recovery(&r);
    return yielded;
}

// After a generator's finally, which ran with the exception leaving its try taken into
// `held`: that exception is pending again, unless the finally raised its own. True when an
// exception is pending.
inline bool after_finally(BaseException*& held)
{
    if (held != nullptr && !raised())
        raise(held);
    held = nullptr;
    return raised();
}

// The end of a generator's with block whose body has a yield: __exit__ gets the exception
// leaving the block (pending, or nullptr), and its true return suppresses it. True when an
// exception is pending.
template <class Manager>
bool exit_with(Manager* manager)
{
    BaseException* pending = take_raised();
    const bool suppress = manager->exit_(pending);
    if (pending != nullptr && !suppress && !raised())
        raise(pending);
    return raised();
}

// The same, telling whether __exit__ suppressed an exception: a return, break or continue
// that a finally in the block cancelled by raising stays cancelled.
template <class Manager>
bool exit_with(Manager* manager, bool& suppressed)
{
    BaseException* pending = take_raised();
    const bool suppress = manager->exit_(pending);
    suppressed = pending != nullptr && suppress;
    if (pending != nullptr && !suppress && !raised())
        raise(pending);
    return raised();
}

// The iterator a generator keeps in a field while it loops over a container.
template <class C>
using iterator_of = decltype(std::declval<C&>().begin());

namespace detail {

// close() left an exception (e), or the generator yielded instead of finishing (e null):
// reported as CPython reports an exception in a dropped generator's close(), then dropped.
SNAKEHEAD_COLD void close_ignored(const char* generator, BaseException* e);

}  // namespace detail

// What CPython does when a for loop lets go of a generator before it finished (break,
// return, an exception or a fault leaving the loop): the generator is dropped, and its
// close() raises GeneratorExit where it is suspended, so its finally clauses and __exit__
// calls run. An exception they leave, or a yield instead of finishing, is reported as
// "Exception ignored" and dropped, as CPython does; an exception pending when the loop was
// left stays pending. A generator that has not started, or has finished, is only marked
// finished.
template <class Y>
void close_generator(Iterator<Y>* g)
{
    if (g->state <= 0) {
        g->state = -1;
        return;
    }
    BaseException* pending = take_raised();
    raise(make<GeneratorExit>());
    Y out{};
    const bool yielded = g->next(out);
    g->state = -1;
    if (yielded)
        detail::close_ignored(descriptor_of(g)->name, nullptr);
    else if (raised() && !raised_is<GeneratorExit>())
        detail::close_ignored(descriptor_of(g)->name, ctx().raised);
    ctx().raised = pending;
}

// -- generators as values (g.close(), next(g), g.send(v), g.throw(e)) ---------------------

// g.close() called by the script: GeneratorExit where the generator is suspended, as above,
// but an exception its cleanups leave is pending afterwards (close() raises it), and a yield
// instead of finishing is CPython's RuntimeError, a fault here (no user exception names it).
template <class Y>
void close_by_hand(Iterator<Y>* g)
{
    if (g->state <= 0) {
        g->state = -1;
        return;
    }
    raise(make<GeneratorExit>());
    Y out{};
    const bool yielded = g->next(out);
    g->state = -1;
    if (yielded) {
        ctx().raised = nullptr;
        fault(FaultKind::RuntimeError, "generator ignored GeneratorExit");
    }
    if (raised_is<GeneratorExit>())
        ctx().raised = nullptr;
}

// next(g): the next value, or StopIteration (pending) when the generator has finished.
template <class Y>
Y next_or_stop(Iterator<Y>* g)
{
    Y out{};
    if (g->next(out))
        return out;
    if (!raised())
        raise(make<StopIteration>());
    return out;
}

namespace detail {
template <class T>
inline constexpr bool is_variant_v = false;
template <class... Ts>
inline constexpr bool is_variant_v<std::variant<Ts...>> = true;
}  // namespace detail

// next(g, default): the next value, or the default when the generator has finished. A
// default of another type comes as the union of the two (`int | None`), which is returned.
template <class Y, class D>
std::conditional_t<detail::is_variant_v<D> && !std::is_same_v<D, Y>, D, Y> next_or(Iterator<Y>* g, const D& otherwise)
{
    Y out{};
    if (g->next(out))
        return out;
    if (raised())
        return out;
    return otherwise;
}

namespace detail {

template <class T>
bool is_none_value(const T& v)
{
    if constexpr (std::is_same_v<T, NoneType>)
        return true;
    else if constexpr (std::is_pointer_v<T>)
        return v == nullptr;
    else if constexpr (requires { std::holds_alternative<std::monostate>(v); })
        return std::holds_alternative<std::monostate>(v);
    else
        return false;
}

}  // namespace detail

// g.send(v): v becomes the value of the yield the generator is suspended at, and it runs to
// its next yield. A generator that has not started takes only None (CPython's TypeError, a
// fault here).
template <class Y, class S, class R>
Y send(Generator<Y, S, R>* g, const std::type_identity_t<S>& v)
{
    if (g->state == 0 && !detail::is_none_value(v))
        fault(FaultKind::TypeError, "can't send non-None value to a just-started generator");
    g->sent = v;
    return next_or_stop<Y>(g);
}

// g.throw(e): e is raised where the generator is suspended, and it runs on from there: the
// value it yields next, or StopIteration if it finishes, or e (or what its handlers raise)
// pending. A generator that has not started finishes at once, and e is pending; so for one
// that has finished.
template <class Y>
Y throw_into(Iterator<Y>* g, BaseException* e)
{
    Y out{};
    if (g->state <= 0) {
        g->state = -1;
        raise(e);
        return out;
    }
    raise(e);
    if (g->next(out))
        return out;
    if (!raised())
        raise(make<StopIteration>());
    return out;
}

// One step of `yield from sub` (and of `await` of a coroutine): true when sub yielded, its
// value in out; false when it finished (its return value in sub->returned) or left an
// exception pending. An exception pending here (throw()) is raised where sub is suspended,
// except GeneratorExit (close()): sub is closed first, as by g.close(), and then
// GeneratorExit is pending here, or what sub's close() raised, as CPython does.
namespace detail {
template <class Y>
Y element_of(Iterator<Y>*);
}  // namespace detail

// A value of an inner generator's element type as the outer one's (yield from a generator of
// a subclass, or of a member of the outer one's union).
template <class Target, class E>
Target as_element(const E& v)
{
    if constexpr (detail::is_variant_v<E> && !std::is_same_v<E, Target>)
        return union_cast<Target>(v);
    else
        return v;
}

template <class G, class Y>
bool delegate(G* sub, Y& out)
{
    if (raised_is<GeneratorExit>()) {
        BaseException* e = take_raised();
        close_by_hand(sub);
        if (!raised())
            raise(e);
        return false;
    }
    using E = decltype(detail::element_of(sub));
    if constexpr (std::is_same_v<E, Y>) {
        return sub->next(out);
    } else {
        E v{};
        if (!sub->next(v))
            return false;
        out = as_element<Y>(v);
        return true;
    }
}

// After `await w` of a host awaitable suspended (or found it ready): true, with its error
// pending, when the wait failed (the waited task failed, faulted, or was cancelled).
inline bool await_failed(Awaitable* w)
{
    if (w->error == nullptr)
        return false;
    raise(w->error);
    return true;
}

// with manager as value: body(value)
// __exit__ gets the user exception leaving the block, or nullptr (also for a
// fault, which has no exception object in step 0); its true return suppresses
// a user exception, never a fault.
namespace detail {

// with_ after __enter__: run() under a cleanup region that calls __exit__.
template <class Manager, class Run>
SNAKEHEAD_NOINLINE bool with_entered(Manager* manager, Run&& run)
{
    if (raised())
        return false;
    Recovery r;
    if (setjmp(r.jump) != 0) {
        manager->exit_(nullptr);
        refault();
    }
    push_recovery(&r);
    run();
    pop_recovery(&r);
    BaseException* pending = take_raised();
    const bool suppress = manager->exit_(pending);
    if (pending != nullptr && !suppress && !raised())
        raise(pending);
    return pending != nullptr && suppress;
}

}  // namespace detail

// __enter__ may return a value (bound by `as`) or nothing; the body takes the value when it
// binds one (`with m as v`), nothing otherwise (`with m:`). True when __exit__ suppressed an
// exception: a return, break or continue that a finally in the block cancelled by raising
// stays cancelled.
template <class Manager, class Body>
bool with_(Manager* manager, Body&& body)
{
    if constexpr (std::is_void_v<decltype(manager->enter_())>) {
        manager->enter_();
        return detail::with_entered(manager, [&] { body(); });
    } else {
        auto value = manager->enter_();
        return detail::with_entered(manager, [&] {
            if constexpr (std::is_invocable_v<Body&, decltype(value)&>)
                body(value);
            else
                body();
        });
    }
}

// For the host: run f(); true if it faulted (the fault was caught here, the
// host reports it).
template <class F>
SNAKEHEAD_NOINLINE bool guarded_call(F&& f)
{
    Recovery r;
#if defined(SNAKEHEAD_DEBUG)
    if (snakehead::gc::in_finalizer()) [[unlikely]]
        finalizer_misuse("runs script code");
#endif
    if (setjmp(r.jump) != 0) {
        ctx().fault.pending = false;
        return true;
    }
    push_recovery(&r);
    snakehead::gc::set_unrooted_frames(snakehead::gc::unrooted_frames() + 1);
    f();
    snakehead::gc::set_unrooted_frames(snakehead::gc::unrooted_frames() - 1);
    pop_recovery(&r);
    return entry_uncaught();
}

// For the host: body(i) for i in [0, count) under one recovery point; after a
// fault in body(i), on_fault(i) runs and the loop goes on with i + 1.
template <class Body, class OnFault>
SNAKEHEAD_NOINLINE void guarded_loop(std::int64_t count, Body&& body, OnFault&& on_fault)
{
    volatile std::int64_t i = 0;   // a local of the setjmp caller, read after longjmp
    Recovery r;
    if (setjmp(r.jump) != 0) {
        ctx().fault.pending = false;
        on_fault(static_cast<std::int64_t>(i));
        i = i + 1;
    }
    push_recovery(&r);
    snakehead::gc::set_unrooted_frames(r.script_depth + 1);   // again after a fault, which restored it
    for (; i < count; i = i + 1) {
        body(static_cast<std::int64_t>(i));
        if (entry_uncaught())
            on_fault(static_cast<std::int64_t>(i));
    }
    snakehead::gc::set_unrooted_frames(r.script_depth);
    pop_recovery(&r);
}

// The entry of a stand-alone program: a fault or an uncaught user exception
// ends it the way an uncaught exception ends a CPython program (exit status 1).
int run_main(void (*body)(), int argc, char** argv);

// The entry of a host's own program (a driver): sys.argv is set and body runs at script depth
// 0, so it may collect between the host entries it makes (guarded_call, guarded_loop).
int run_host(void (*body)(), int argc, char** argv);

}  // namespace snakehead
