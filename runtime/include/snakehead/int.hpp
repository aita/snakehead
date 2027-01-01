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
// Of any size (the word below, SNAKEHEAD_INT_BITS 0, the default), or with SNAKEHEAD_INT_BITS N
// (--int 64, --int 32) N bits whose arithmetic wraps modulo 2**N as iN's does (the specification,
// sections 3.3 and 8.1 item 20). Where the compiler proves a value's range it writes
// a machine integer instead. There is no implicit conversion back to std::int64_t, so no signed C++
// arithmetic, whose overflow is undefined, happens by accident.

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

// The int's size, SNAKEHEAD_INT_BITS: 0 for any size (the default), 64 or 32 for so many bits
// that wrap; SNAKEHEAD_BIGINT says 1 for the first. Either may be given; not two that disagree.
#if !defined(SNAKEHEAD_INT_BITS) && defined(SNAKEHEAD_BIGINT) && !SNAKEHEAD_BIGINT
#define SNAKEHEAD_INT_BITS 64
#elif !defined(SNAKEHEAD_INT_BITS)
#define SNAKEHEAD_INT_BITS 0
#endif
#ifndef SNAKEHEAD_BIGINT
#define SNAKEHEAD_BIGINT (SNAKEHEAD_INT_BITS == 0)
#endif
#if (SNAKEHEAD_INT_BITS != 0 && SNAKEHEAD_INT_BITS != 64 && SNAKEHEAD_INT_BITS != 32) || (SNAKEHEAD_BIGINT != 0) != (SNAKEHEAD_INT_BITS == 0)
#error "SNAKEHEAD_INT_BITS is 0, 64 or 32, and SNAKEHEAD_BIGINT 1 for 0 alone"
#endif

// The same for the code a program is compiled to, which says which it was made for.
inline constexpr int int_bits = SNAKEHEAD_INT_BITS;
namespace detail {
// The bits a machine integer has that holds an int (of any size: a small one's); the largest and
// the smallest value of that many; and whether a float's whole part has at most that many.
inline constexpr int word_bits = SNAKEHEAD_INT_BITS == 32 ? 32 : 64;
inline constexpr std::int64_t word_max = word_bits == 32 ? std::int64_t{INT32_MAX} : INT64_MAX;
inline constexpr std::int64_t word_min = -word_max - 1;
inline constexpr const char* float_past_int = word_bits == 32 ? "the int of this float does not fit in 32 bits" : "the int of this float does not fit in 64 bits";
SNAKEHEAD_INLINE constexpr bool word_holds(std::int64_t v) { return word_bits == 64 || (v >= word_min && v <= word_max); }
SNAKEHEAD_INLINE constexpr bool word_holds(double whole)
{
    if constexpr (word_bits == 32)
        return whole > -2147483649.0 && whole < 2147483648.0;
    else
        return whole >= -9223372036854775808.0 && whole < 9223372036854775808.0;
}
}  // namespace detail

// -- snakehead::i128 (docs/design/integers.md section 3) -------------------------------------
//
// A machine integer of 128 bits for a value the compiler proves fits 128 bits but not 64 (a
// sum or a product of two 64-bit values, C9b): __int128 where the compiler has it, else a
// struct of two words (MSVC; SNAKEHEAD_I128_STRUCT forces it, for its tests). No operation
// checks for overflow: the proof is the check. i128_lo and i128_hi read its two halves.
#if defined(__SIZEOF_INT128__) && !defined(SNAKEHEAD_I128_STRUCT)
using i128 = __int128;
SNAKEHEAD_INLINE constexpr std::uint64_t i128_lo(i128 v) { return static_cast<std::uint64_t>(v); }
SNAKEHEAD_INLINE constexpr std::int64_t i128_hi(i128 v) { return static_cast<std::int64_t>(v >> 64); }
#else
namespace detail {
// the 128-bit product of two unsigned 64-bit values, by 32-bit halves
SNAKEHEAD_INLINE constexpr std::uint64_t mul_u64_wide(std::uint64_t a, std::uint64_t b, std::uint64_t& hi)
{
    const std::uint64_t a0 = a & 0xFFFFFFFFu, a1 = a >> 32, b0 = b & 0xFFFFFFFFu, b1 = b >> 32;
    const std::uint64_t p00 = a0 * b0, p01 = a0 * b1, p10 = a1 * b0, p11 = a1 * b1;
    const std::uint64_t mid = (p00 >> 32) + (p01 & 0xFFFFFFFFu) + (p10 & 0xFFFFFFFFu);
    hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32);
    return (mid << 32) | (p00 & 0xFFFFFFFFu);
}
}  // namespace detail
struct i128 {
    std::uint64_t lo = 0;
    std::uint64_t hi = 0;   // the high word's bits (two's complement)
    constexpr i128() = default;
    constexpr i128(std::int64_t v) : lo(static_cast<std::uint64_t>(v)), hi(v < 0 ? ~std::uint64_t(0) : 0) {}
    friend SNAKEHEAD_INLINE constexpr i128 operator+(i128 a, i128 b)
    {
        i128 r;
        r.lo = a.lo + b.lo;
        r.hi = a.hi + b.hi + (r.lo < a.lo ? 1 : 0);
        return r;
    }
    friend SNAKEHEAD_INLINE constexpr i128 operator-(i128 a, i128 b)
    {
        i128 r;
        r.lo = a.lo - b.lo;
        r.hi = a.hi - b.hi - (a.lo < b.lo ? 1 : 0);
        return r;
    }
    friend SNAKEHEAD_INLINE constexpr i128 operator-(i128 a) { return i128(0) - a; }
    // the low 128 bits of the product, which is the product where it fits (proven)
    friend SNAKEHEAD_INLINE constexpr i128 operator*(i128 a, i128 b)
    {
        i128 r;
        std::uint64_t h = 0;
        r.lo = detail::mul_u64_wide(a.lo, b.lo, h);
        r.hi = h + a.lo * b.hi + a.hi * b.lo;
        return r;
    }
};
SNAKEHEAD_INLINE constexpr std::uint64_t i128_lo(i128 v) { return v.lo; }
SNAKEHEAD_INLINE constexpr std::int64_t i128_hi(i128 v) { return static_cast<std::int64_t>(v.hi); }
#endif

// -- the word (SNAKEHEAD_BIGINT, 1 by default; docs/design/integers.md section 1) ---------------
//
// With big integers on, an Int is the word of section 1: a small integer (-2**62 ... 2**62 - 1)
// held as twice its value, or a big one, a bigint::Big on the collector's heap whose address + 1
// is the word. One form per value: a result in the small range is always the small word, so a
// small Int never equals a big one (two Bigs compare by their digits). The fast paths below work on small words; every
// other case goes to the library (bigint.hpp, bigint.cpp). With SNAKEHEAD_BIGINT 0 an Int is
// SNAKEHEAD_INT_BITS bits that wrap (the build option --int; the specification, sections 3.3 and 8.1 item 20).

namespace bigint {
using word = std::int64_t;
inline constexpr std::int64_t small_min = -(std::int64_t{1} << 62);
inline constexpr std::int64_t small_max = (std::int64_t{1} << 62) - 1;
inline constexpr word false_word = 3;
inline constexpr word true_word = 7;
inline constexpr bool is_small(word w) { return (w & 1) == 0; }
inline constexpr bool is_big(word w) { return (w & 3) == 1; }
inline constexpr bool is_bool(word w) { return w == false_word || w == true_word; }
inline constexpr bool fits_small(std::int64_t v) { return v >= small_min && v <= small_max; }
// the word of a value in the small range: no overflow, which a signed product says, so that
// small_value(from_small(v)) is v to the C++ compiler too
SNAKEHEAD_INLINE constexpr word from_small(std::int64_t v) { return v * 2; }
// the value of a small word (C++20 shifts a negative value arithmetically)
inline constexpr std::int64_t small_value(word w) { return w >> 1; }
inline constexpr word from_bool(bool b) { return b ? true_word : false_word; }
// The library's functions the Int's slow paths call (bigint.hpp says what each does). The library
// is the core's (snakehead/core/bigint.hpp); an operation that cannot raise is its call, and one
// that can turns the status into the exception (bigint.cpp). Neither is ever inlined (SNK_OUT, SNAKEHEAD_COLD):
// link-time optimisation put them into the hot code of every loop with an int in it. Not clang's preserve_most, which
// would spare that code's registers: clang 18 miscompiles it (docs/design/integers.md section 9).
inline word from_i64(std::int64_t v) { return snk_int_from_i64(v); }
inline word from_u64(std::uint64_t v) { return snk_int_from_u64(v); }
inline word from_i128(std::int64_t hi, std::uint64_t lo) { return snk_int_from_i128(hi, lo); }   // the two's complement halves
SNAKEHEAD_RAISES SNAKEHEAD_COLD word from_double(double x);
inline bool to_i64(word w, std::int64_t& out)
{
    const snk_int_i64 r = snk_int_to_i64(w);
    if (r.fits)
        out = r.value;
    return r.fits;
}
inline bool to_u64(word w, std::uint64_t& out)
{
    const snk_int_u64 r = snk_int_to_u64(w);
    if (r.fits)
        out = r.value;
    return r.fits;
}
inline std::uint64_t low_bits(word w) { return snk_int_low_bits(w); }
inline int sign(word w) { return snk_int_sign(w); }
inline std::int64_t bit_length(word w) { return snk_int_bit_length(w); }
inline std::int64_t bit_count(word w) { return snk_int_bit_count(w); }
inline word gcd(word a, word b) { return snk_int_gcd(a, b); }   // gcd(|a|, |b|)
inline word add(word a, word b) { return snk_int_add(a, b); }
inline word sub(word a, word b) { return snk_int_sub(a, b); }
inline word mul(word a, word b) { return snk_int_mul(a, b); }
// The same, built in a's cell where a is the caller's to overwrite (eager freeing: an owned
// operand, docs/design/integers.md section 7), a big int of the current heap with the capacity
// for the result; otherwise a new one, as add, sub and mul.
inline word add_into(word a, word b) { return snk_int_add_into(a, b); }
inline word sub_into(word a, word b) { return snk_int_sub_into(a, b); }
inline word mul_into(word a, word b) { return snk_int_mul_into(a, b); }
inline word or_into(word a, word b) { return snk_int_or_into(a, b); }
// A new big int of the current heap with a's value (a big int, maybe of another heap or a
// constant): jobs' send().
inline word copy(word a) { return snk_int_copy(a); }
inline word neg(word a) { return snk_int_neg(a); }
inline word abs(word a) { return snk_int_abs(a); }
inline word invert(word a) { return snk_int_invert(a); }
inline word and_(word a, word b) { return snk_int_and(a, b); }
inline word or_(word a, word b) { return snk_int_or(a, b); }
inline word xor_(word a, word b) { return snk_int_xor(a, b); }
SNAKEHEAD_RAISES SNAKEHEAD_COLD word floordiv(word a, word b);
SNAKEHEAD_RAISES SNAKEHEAD_COLD word mod(word a, word b);
SNAKEHEAD_RAISES SNAKEHEAD_COLD word divmod(word a, word b, word* rem);
SNAKEHEAD_RAISES SNAKEHEAD_COLD word lshift(word a, word n);
SNAKEHEAD_RAISES SNAKEHEAD_COLD word rshift(word a, word n);
inline word pow(word a, word n) { return snk_int_pow(a, n); }
SNAKEHEAD_RAISES SNAKEHEAD_COLD word pow_mod(word a, word n, word m);
inline int compare(word a, word b) { return snk_int_compare(a, b); }
SNAKEHEAD_COLD int compare_i64(word a, std::int64_t b);
SNAKEHEAD_COLD int compare_u64(word a, std::uint64_t b);
inline int compare_double(word a, double x) { return snk_int_compare_double(a, x); }
inline std::int64_t hash(word a) { return snk_int_hash(a); }
SNAKEHEAD_RAISES SNAKEHEAD_COLD double to_double(word a);
SNAKEHEAD_RAISES SNAKEHEAD_COLD double truediv(word a, word b);
}  // namespace bigint

namespace detail {
// What a function apart gives through a reference, by way of a variable of this path's own: given the caller's,
// that would be kept in memory on every path.
template <class T, class Call>
SNAKEHEAD_INLINE bool by_way(T& out, Call call)
{
    T own{};
    if (!call(own)) [[unlikely]]
        return false;
    out = own;
    return true;
}
// A big Int's value as a machine integer; a fatal error for one past 64 bits, which the code that
// may meet one asks for first (value_fits, index_fits, count_fits, below).
SNAKEHEAD_COLD std::int64_t big_to_i64(bigint::word w);
[[noreturn]] SNAKEHEAD_COLD void counted_out(const char* field);   // a counter past the small ints (counted, below): a fatal error
bool big_to_float(bigint::word w, double& out);   // as to_float() below
// a << n, n not negative, and a / b, b not 0: their OverflowErrors pending.
bigint::word big_lshift(bigint::word a, bigint::word n);
SNAKEHEAD_COLD bool big_truediv(bigint::word a, bigint::word b, double& out);
// the overflow-checked word arithmetic of two small words: false when the result leaves int64,
// which is exactly when it leaves the small range (both operands being twice their values)
SNAKEHEAD_INLINE bool word_add(std::int64_t a, std::int64_t b, std::int64_t& r)
{
#if defined(__GNUC__) || defined(__clang__)
    return !__builtin_add_overflow(a, b, &r);
#else
    r = static_cast<std::int64_t>(static_cast<std::uint64_t>(a) + static_cast<std::uint64_t>(b));
    return ((a ^ r) & (b ^ r)) >= 0;
#endif
}
SNAKEHEAD_INLINE bool word_sub(std::int64_t a, std::int64_t b, std::int64_t& r)
{
#if defined(__GNUC__) || defined(__clang__)
    return !__builtin_sub_overflow(a, b, &r);
#else
    r = static_cast<std::int64_t>(static_cast<std::uint64_t>(a) - static_cast<std::uint64_t>(b));
    return ((a ^ b) & (a ^ r)) >= 0;
#endif
}
// a + b and a - b of two words: false when one of them is a big one's, or the result is. With b
// a constant (n += 1) the sum's own low bit is a's, so that a small word is in no second
// register, and what is asked of the result next finds its tag known.
SNAKEHEAD_INLINE bool small_add(std::int64_t a, std::int64_t b, std::int64_t& r)
{
#if defined(__GNUC__) || defined(__clang__)
    if (__builtin_constant_p(b) && (b & 1) == 0) {
        if (word_add(a, b, r)) [[likely]]
            if ((r & 1) == 0) [[likely]]
                return true;
        return false;
    }
#endif
    if (((a | b) & 1) == 0) [[likely]]
        if (word_add(a, b, r)) [[likely]]   // (two tests: joined, clang keeps the flag in a register)
            return true;
    return false;
}
SNAKEHEAD_INLINE bool small_sub(std::int64_t a, std::int64_t b, std::int64_t& r)
{
#if defined(__GNUC__) || defined(__clang__)
    if (__builtin_constant_p(b) && (b & 1) == 0) {
        if (word_sub(a, b, r)) [[likely]]
            if ((r & 1) == 0) [[likely]]
                return true;
        return false;
    }
#endif
    if (((a | b) & 1) == 0) [[likely]]
        if (word_sub(a, b, r)) [[likely]]
            return true;
    return false;
}
SNAKEHEAD_INLINE bool word_mul(std::int64_t a, std::int64_t b, std::int64_t& r)
{
#if defined(__GNUC__) || defined(__clang__)
    return !__builtin_mul_overflow(a, b, &r);
#else
    std::int64_t hi = 0;
    r = _mul128(a, b, &hi);
    return hi == (r >> 63);
#endif
}
}  // namespace detail

#if SNAKEHEAD_BIGINT
class Int {
public:
    constexpr Int() = default;
    // Assigned only as a variable, never as a temporary: a container gives an element as a
    // value, and xs[i] = v on it would store nothing (set() stores; SPEC.md 5.3 T7).
    Int(const Int&) = default;
    Int(Int&&) = default;
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    // (a field takes a result past the small ints by an assignment that names no holder, `self.n = self.n + k`: this place is noted, which
    // is in the holder; of a variable it says nothing. The copy constructor stays the default one: an Int is passed in a register)
    SNAKEHEAD_INLINE constexpr Int& operator=(const Int& v) &
    {
        w_ = v.w_;
        if (!is_small()) [[unlikely]]
            if (!std::is_constant_evaluated())
                snakehead::gc::changed(this);
        return *this;
    }
#else
    Int& operator=(const Int&) & = default;
    Int& operator=(Int&&) & = default;
#endif
    Int& operator=(const Int&) && = delete;
    Int& operator=(Int&&) && = delete;
    // A value of any 64-bit size: the small word, or a Big made for it (outside the small range).
    inline constexpr Int(std::int64_t v) : w_(bigint::fits_small(v) ? bigint::from_small(v) : bigint::from_i64(v)) {}
    // No silent float to int: int(x) is snakehead::to_int, which checks the range.
    template <class F>
        requires std::is_floating_point_v<F>
    Int(F) = delete;
    inline constexpr Int(int v) : w_(bigint::from_small(v)) {}
    // Another signed integer type of 64 bits or fewer: on a 32-bit ARM target std::int32_t is a
    // long, neither int nor std::int64_t, which would make Int(std::int32_t) ambiguous.
    template <class T>
        requires(std::is_integral_v<T> && std::is_signed_v<T> && !std::is_same_v<T, int> && !std::is_same_v<T, std::int64_t>
                 && sizeof(T) <= sizeof(std::int64_t))
    inline constexpr Int(T v) : Int(static_cast<std::int64_t>(v)) {}
    // The Int of a word the library made (bigint.hpp: never a bool's here).
    static SNAKEHEAD_INLINE constexpr Int of_word(bigint::word w)
    {
        Int r;
        r.w_ = w;
        return r;
    }
    // (a fixed size's: an int of any size holds every one)
    static SNAKEHEAD_INLINE constexpr Int wrapped(std::int64_t v) { return Int(v); }
    static SNAKEHEAD_INLINE constexpr Int fit(std::int64_t v) { return Int(v); }
    static SNAKEHEAD_INLINE constexpr Int fit(Int v) { return v; }
    // A container's length, which is small.
    static SNAKEHEAD_INLINE constexpr Int of_size(std::size_t n) { return of_word(bigint::from_small(static_cast<std::int64_t>(n))); }
    static inline Int from_u64(std::uint64_t v) { return v <= static_cast<std::uint64_t>(bigint::small_max) ? Int(static_cast<std::int64_t>(v)) : of_word(bigint::from_u64(v)); }
    // A 128-bit machine integer's value (C9b: a sum or a product of two 64-bit values).
    static SNAKEHEAD_INLINE Int from_i128(i128 v)
    {
        const std::uint64_t lo = i128_lo(v);
        const std::int64_t hi = i128_hi(v);
        if (hi == (static_cast<std::int64_t>(lo) >> 63)) [[likely]]
            return Int(static_cast<std::int64_t>(lo));
        return of_word(bigint::from_i128(hi, lo));
    }
    inline constexpr bigint::word word() const { return w_; }
    inline constexpr bool is_small() const { return bigint::is_small(w_); }
    // The value as a machine integer: one past 64 bits is a fatal error (detail::big_to_i64).
    SNAKEHEAD_INLINE constexpr std::int64_t value() const { return is_small() ? bigint::small_value(w_) : detail::big_to_i64(w_); }
    // The value clamped to 64 bits (a slice's bound, which CPython clamps the same way).
    inline std::int64_t clamped() const
    {
        if (is_small())
            return bigint::small_value(w_);
        std::int64_t v = 0;
        if (bigint::to_i64(w_, v))
            return v;
        return bigint::sign(w_) < 0 ? INT64_MIN : INT64_MAX;
    }
    // The low 64 bits of the two's complement (i64(x), u64(x) and the narrower widths).
    SNAKEHEAD_INLINE std::uint64_t low_bits() const { return is_small() ? static_cast<std::uint64_t>(bigint::small_value(w_)) : bigint::low_bits(w_); }
    inline int sign() const { return is_small() ? (w_ > 0) - (w_ < 0) : bigint::sign(w_); }

    friend SNAKEHEAD_INLINE Int operator+(Int a, Int b)
    {
        std::int64_t r;
        if (detail::small_add(a.w_, b.w_, r)) [[likely]]
            return of_word(r);
        return of_word(bigint::add(a.w_, b.w_));
    }
    friend SNAKEHEAD_INLINE Int operator-(Int a, Int b)
    {
        std::int64_t r;
        if (detail::small_sub(a.w_, b.w_, r)) [[likely]]
            return of_word(r);
        return of_word(bigint::sub(a.w_, b.w_));
    }
    friend SNAKEHEAD_INLINE Int operator*(Int a, Int b)
    {
        std::int64_t r;
        if (((a.w_ | b.w_) & 1) == 0) [[likely]]
            if (detail::word_mul(bigint::small_value(a.w_), b.w_, r)) [[likely]]   // (two tests: joined, clang keeps the flag in a register)
                return of_word(r);
        return of_word(bigint::mul(a.w_, b.w_));
    }
    // n * 0: the literal 0 is also a null pointer constant, which converts to a str (s * n) or a
    // list handle (xs * n) as well as to an Int; an exact match for an int ends the ambiguity. For an
    // int alone: C++ would narrow a std::int64_t to the parameter (xs[0] *= 2**40).
    friend SNAKEHEAD_INLINE Int operator*(Int a, std::same_as<int> auto b) { return a * Int(b); }
    friend SNAKEHEAD_INLINE Int operator*(std::same_as<int> auto a, Int b) { return Int(a) * b; }
    friend SNAKEHEAD_INLINE Int operator-(Int a)
    {
        if (a.is_small() && a.w_ != bigint::from_small(bigint::small_min)) [[likely]]
            return of_word(-a.w_);
        return of_word(bigint::neg(a.w_));
    }
    // Python's %: the sign of the divisor. The compiler writes the operator for a constant
    // divisor other than zero; a zero one leaves ZeroDivisionError pending and gives 0 (the
    // generated code's form for a divisor that may be zero is mod(a, b, out), below).
    friend SNAKEHEAD_INLINE Int operator%(Int a, Int b)
    {
        if (b.w_ == 0) [[unlikely]]
            return raise_zero_division(), Int{};
        if (((a.w_ | b.w_) & 1) == 0) [[likely]] {
            const std::int64_t x = bigint::small_value(a.w_), y = bigint::small_value(b.w_);
            // neither negative (most of them: an index, a counter, a generator's state): the
            // unsigned remainder is Python's, with no sign to put right
            if ((x | y) >= 0) [[likely]]
                return of_word(bigint::from_small(x % y));
        }
        // a negative operand, or a big one: out of line, so that a function that is little more
        // than a % stays small enough to inline
        return of_word(bigint::mod(a.w_, b.w_));
    }
    // & | ^ ~ of small words stay small words (twice the value: the low bit 0 is kept)
    friend SNAKEHEAD_INLINE Int operator&(Int a, Int b) { return ((a.w_ | b.w_) & 1) == 0 ? of_word(a.w_ & b.w_) : of_word(bigint::and_(a.w_, b.w_)); }
    friend SNAKEHEAD_INLINE Int operator|(Int a, Int b) { return ((a.w_ | b.w_) & 1) == 0 ? of_word(a.w_ | b.w_) : of_word(bigint::or_(a.w_, b.w_)); }
    friend SNAKEHEAD_INLINE Int operator^(Int a, Int b) { return ((a.w_ | b.w_) & 1) == 0 ? of_word(a.w_ ^ b.w_) : of_word(bigint::xor_(a.w_, b.w_)); }
    friend SNAKEHEAD_INLINE Int operator~(Int a) { return a.is_small() ? of_word(~a.w_ ^ 1) : of_word(bigint::invert(a.w_)); }
    SNAKEHEAD_INLINE Int& operator+=(Int b) { return *this = *this + b; }
    SNAKEHEAD_INLINE Int& operator-=(Int b) { return *this = *this - b; }
    SNAKEHEAD_INLINE Int& operator*=(Int b) { return *this = *this * b; }

    // One form per value: a small word is never equal to a big one, two small words are equal
    // exactly when they are the same; two Bigs by their digits. Written out rather than
    // `= default`ed through <=>: MSVC wants <compare> in every translation unit that compares.
    friend SNAKEHEAD_INLINE bool operator==(Int a, Int b)
    {
        if (a.w_ == b.w_)
            return true;
        if (((a.w_ & b.w_) & 1) == 0) [[likely]]   // one of them small
            return false;
        return bigint::compare(a.w_, b.w_) == 0;
    }
    friend SNAKEHEAD_INLINE bool operator!=(Int a, Int b) { return !(a == b); }
    friend SNAKEHEAD_INLINE bool operator<(Int a, Int b) { return ((a.w_ | b.w_) & 1) == 0 ? a.w_ < b.w_ : bigint::compare(a.w_, b.w_) < 0; }
    friend SNAKEHEAD_INLINE bool operator<=(Int a, Int b) { return ((a.w_ | b.w_) & 1) == 0 ? a.w_ <= b.w_ : bigint::compare(a.w_, b.w_) <= 0; }
    friend SNAKEHEAD_INLINE bool operator>(Int a, Int b) { return b < a; }
    friend SNAKEHEAD_INLINE bool operator>=(Int a, Int b) { return b <= a; }

    // Against a C++ integer, as integers (I0: without these an integer would take the (Int,
    // double) overloads below). A small Int against a value in the small range (a constant, nearly
    // always) compares as words; a big one goes to the library.
    template <detail::int_operand T, class Op>
    friend SNAKEHEAD_INLINE bool compare_operand_(Int a, T b, Op op)
    {
        if (a.is_small()) [[likely]] {
            if constexpr (detail::wide_unsigned<T>) {
                const std::int64_t x = bigint::small_value(a.w_);
                return x < 0 ? op(-1, 0) : op(static_cast<std::uint64_t>(x), static_cast<std::uint64_t>(b));
            } else if (bigint::fits_small(static_cast<std::int64_t>(b)))
                return op(a.w_, bigint::from_small(static_cast<std::int64_t>(b)));
            else
                return b < 0 ? op(1, 0) : op(-1, 0);
        }
        if constexpr (detail::wide_unsigned<T>)
            return op(bigint::compare_u64(a.w_, b), 0);
        else
            return op(bigint::compare_i64(a.w_, static_cast<std::int64_t>(b)), 0);
    }
    template <detail::int_operand T>
    friend SNAKEHEAD_INLINE bool operator==(Int a, T b) { return compare_operand_(a, b, [](auto x, auto y) { return x == y; }); }
    template <detail::int_operand T>
    friend SNAKEHEAD_INLINE bool operator!=(Int a, T b) { return !(a == b); }
    template <detail::int_operand T>
    friend SNAKEHEAD_INLINE bool operator<(Int a, T b) { return compare_operand_(a, b, [](auto x, auto y) { return x < y; }); }
    template <detail::int_operand T>
    friend SNAKEHEAD_INLINE bool operator>(Int a, T b) { return compare_operand_(a, b, [](auto x, auto y) { return x > y; }); }
    template <detail::int_operand T>
    friend SNAKEHEAD_INLINE bool operator<=(Int a, T b) { return compare_operand_(a, b, [](auto x, auto y) { return x <= y; }); }
    template <detail::int_operand T>
    friend SNAKEHEAD_INLINE bool operator>=(Int a, T b) { return compare_operand_(a, b, [](auto x, auto y) { return x >= y; }); }
    template <detail::int_operand T>
    friend SNAKEHEAD_INLINE bool operator==(T a, Int b) { return b == a; }
    template <detail::int_operand T>
    friend SNAKEHEAD_INLINE bool operator!=(T a, Int b) { return b != a; }
    template <detail::int_operand T>
    friend SNAKEHEAD_INLINE bool operator<(T a, Int b) { return b > a; }
    template <detail::int_operand T>
    friend SNAKEHEAD_INLINE bool operator<=(T a, Int b) { return b >= a; }
    template <detail::int_operand T>
    friend SNAKEHEAD_INLINE bool operator>(T a, Int b) { return b < a; }
    template <detail::int_operand T>
    friend SNAKEHEAD_INLINE bool operator>=(T a, Int b) { return b <= a; }

private:
    bigint::word w_ = 0;
};

// The Int of a machine integer the compiler proved to be in the small range (Lexpr.int_value).
SNAKEHEAD_INLINE constexpr Int small(std::int64_t v) { return Int::of_word(bigint::from_small(v)); }

// -2**Bits <= v <= 2**Bits: what the copy of a loop for ints within a bound asks of each (compiler/ocaml/src/opt/bounds.ml).
template <int Bits>
SNAKEHEAD_INLINE constexpr bool within(std::int64_t v)
{
    return static_cast<std::uint64_t>(v) + (std::uint64_t{1} << Bits) <= std::uint64_t{2} << Bits;
}
// (a small int's word is twice it)
template <int Bits>
SNAKEHEAD_INLINE constexpr bool within(Int v) { return v.is_small() && within<Bits + 1>(static_cast<std::int64_t>(v.word())); }

// What the quick copy of a loop computes with (compiler/ocaml/src/lower/quick.ml): the value of a small int, an operation of machine
// integers, whether an index counted from the start is inside. Each is false where the copy has to stop, and then has done nothing.
SNAKEHEAD_INLINE bool quick_int(Int v, std::int64_t& out)
{
    if (!v.is_small()) [[unlikely]]
        return false;
    out = v.value();
    return true;
}
// a value for a field that is a std::int64_t: one of the small ints
SNAKEHEAD_INLINE bool quick_fits(std::int64_t n) { return n >= bigint::small_min && n <= bigint::small_max; }
SNAKEHEAD_INLINE bool quick_inside(std::int64_t i, std::int64_t n) { return static_cast<std::uint64_t>(i) < static_cast<std::uint64_t>(n); }
SNAKEHEAD_INLINE bool quick_add(std::int64_t a, std::int64_t b, std::int64_t& out) { return detail::word_add(a, b, out); }
SNAKEHEAD_INLINE bool quick_sub(std::int64_t a, std::int64_t b, std::int64_t& out) { return detail::word_sub(a, b, out); }
SNAKEHEAD_INLINE bool quick_mul(std::int64_t a, std::int64_t b, std::int64_t& out) { return detail::word_mul(a, b, out); }
// a // b and a % b, b > 0 and small as a is
SNAKEHEAD_INLINE bool quick_floordiv(std::int64_t a, std::int64_t b, std::int64_t& out)
{
    if (b <= 0) [[unlikely]]
        return false;
    out = a / b - (a % b < 0 ? 1 : 0);
    return true;
}
SNAKEHEAD_INLINE bool quick_mod(std::int64_t a, std::int64_t b, std::int64_t& out)
{
    if (b <= 0) [[unlikely]]
        return false;
    out = a % b;
    out += out < 0 ? b : 0;
    return true;
}
SNAKEHEAD_INLINE bool quick_rshift(std::int64_t a, std::int64_t b, std::int64_t& out)
{
    if (b < 0) [[unlikely]]
        return false;
    out = a >> (b < 63 ? b : 63);
    return true;
}
SNAKEHEAD_INLINE bool quick_lshift(std::int64_t a, std::int64_t b, std::int64_t& out)
{
    if (b < 0 || b > 62) [[unlikely]]
        return false;
    return detail::word_mul(a, b == 62 ? 0 : std::int64_t{1} << b, out) && (b != 62 || a == 0);
}
// the place of an index, counted from the end where it is negative
SNAKEHEAD_INLINE bool quick_index(std::int64_t i, std::int64_t n, std::int64_t& out)
{
    out = i < 0 ? i + n : i;
    return quick_inside(out, n);
}

// Eager freeing (docs/design/integers.md section 7): the compiler gives back at once a big
// integer that nothing holds any more. A small word or a constant (outside the heap) is left
// alone, and so is the word of the value that replaced it (an operation that returned its
// operand's own cell: none of these does).
namespace detail {
void release_big(bigint::word w) noexcept;
enum class OwnOp : unsigned char { Add, Sub, Mul, And, Or, Xor };
// own::add and the rest past their fast path (bigint.cpp)
SNAKEHEAD_COLD bigint::word own_op(bigint::word a, bigint::word b, OwnOp op, unsigned owned) noexcept;
}
SNAKEHEAD_INLINE void drop(Int old, Int now) noexcept
{
    if (bigint::is_big(old.word()) && old.word() != now.word()) [[unlikely]]
        detail::release_big(old.word());
}
// v = now, the old value of v (which only v held) given back.
SNAKEHEAD_INLINE void replace(Int& v, Int now) noexcept
{
    const Int old = v;
    v = now;
    drop(old, now);
}
// a op b, where the operands M names (1: a, 2: b) are temporaries this operation owns: they
// are given back once the result is made.
// The operands are references: GCC (13, 14) records an inlined call whose class result is
// passed by value as a call's argument at the line where that call starts, so a fault in an
// operand on a continuation line (snakehead::own::add<1>(xs[0] + xs[1],\n xs[i]), the element
// read inlined) would be reported at the statement's first line. Bound to a reference, the
// operand keeps its own line, as with clang.
namespace own {
template <unsigned M>
SNAKEHEAD_INLINE Int settle(Int r, const Int& a, const Int& b) noexcept
{
    if constexpr ((M & 1) != 0)
        drop(a, r);
    if constexpr ((M & 2) != 0)
        drop(b, r);
    return r;
}
// The fast path is the plain operation's: one test of the operands' tags and one of the overflow,
// as two small operands leave nothing to give back. Everything else is one call out of line
// (detail::own_op), which builds the result in an owned first operand's cell where it fits
// (bigint.hpp, add_into) and gives back the operands M names.
template <unsigned M> SNAKEHEAD_INLINE Int add(const Int& a, const Int& b)
{
    std::int64_t r;
    if (detail::small_add(a.word(), b.word(), r)) [[likely]]
        return Int::of_word(r);
    return Int::of_word(detail::own_op(a.word(), b.word(), detail::OwnOp::Add, M));
}
template <unsigned M> SNAKEHEAD_INLINE Int sub(const Int& a, const Int& b)
{
    std::int64_t r;
    if (detail::small_sub(a.word(), b.word(), r)) [[likely]]
        return Int::of_word(r);
    return Int::of_word(detail::own_op(a.word(), b.word(), detail::OwnOp::Sub, M));
}
template <unsigned M> SNAKEHEAD_INLINE Int mul(const Int& a, const Int& b)
{
    std::int64_t r;
    if (((a.word() | b.word()) & 1) == 0) [[likely]]
        if (detail::word_mul(bigint::small_value(a.word()), b.word(), r)) [[likely]]   // (two tests: joined, clang keeps the flag in a register)
            return Int::of_word(r);
    return Int::of_word(detail::own_op(a.word(), b.word(), detail::OwnOp::Mul, M));
}
template <unsigned M> SNAKEHEAD_INLINE Int and_(const Int& a, const Int& b)
{
    if (((a.word() | b.word()) & 1) == 0) [[likely]]
        return Int::of_word(a.word() & b.word());
    return Int::of_word(detail::own_op(a.word(), b.word(), detail::OwnOp::And, M));
}
template <unsigned M> SNAKEHEAD_INLINE Int or_(const Int& a, const Int& b)
{
    if (((a.word() | b.word()) & 1) == 0) [[likely]]
        return Int::of_word(a.word() | b.word());
    return Int::of_word(detail::own_op(a.word(), b.word(), detail::OwnOp::Or, M));
}
template <unsigned M> SNAKEHEAD_INLINE Int xor_(const Int& a, const Int& b)
{
    if (((a.word() | b.word()) & 1) == 0) [[likely]]
        return Int::of_word(a.word() ^ b.word());
    return Int::of_word(detail::own_op(a.word(), b.word(), detail::OwnOp::Xor, M));
}
SNAKEHEAD_INLINE Int neg(const Int& a) { return settle<1>(-a, a, a); }
// The low 64 bits of an owned value, which is given back.
SNAKEHEAD_INLINE std::uint64_t low_bits(const Int& a)
{
    const std::uint64_t u = a.low_bits();
    drop(a, Int());
    return u;
}
}  // namespace own

// The operations that can raise have two forms (COMPILER.md "Exceptions", question 1, "The
// forms"): f(a, b, out), which the generated code tests where it is (SNK_REQUIRE): false when
// the error is pending, out untouched; and f(a, b), the value, 0 with the error pending (the
// compiler's form for a constant operand that cannot fail, and the runtime's own).

// a // b (no C++ operator spells it)
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool floordiv(Int a, Int b, Int& out)
{
    if (b == Int(0)) [[unlikely]]
        return raise_zero_division(), false;
    if (((a.word() | b.word()) & 1) == 0 && b.word() > 0) [[likely]] {
        // by a positive divisor: the quotient rounded down, which is small
        const std::int64_t x = bigint::small_value(a.word()), y = bigint::small_value(b.word());
#if defined(__GNUC__) || defined(__clang__)
        if (__builtin_constant_p(y) && (y & (y - 1)) == 0) {   // 2**k: a shift rounds down
            out = Int::of_word(bigint::from_small(x >> std::countr_zero(static_cast<std::uint64_t>(y))));
            return true;
        }
#endif
        const std::int64_t q = x / y;
        out = Int::of_word(bigint::from_small(q - (x < 0 && q * y != x)));
        return true;
    }
    out = Int::of_word(bigint::floordiv(a.word(), b.word()));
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
    if (b == Int(0)) [[unlikely]]
        return raise_zero_division(), false;
    out = a % b;
    return true;
}

namespace own {
// a // b and a % b with owned operands (M as for add): given back once the result is made, and
// where the operation raised too (nothing reads them again; out is then untouched)
template <unsigned M>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool floordiv(Int a, Int b, Int& out)
{
    const bool ok = snakehead::floordiv(a, b, out);
    (void)settle<M>(ok ? out : Int(0), a, b);
    return ok;
}
template <unsigned M>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool mod(Int a, Int b, Int& out)
{
    const bool ok = snakehead::mod(a, b, out);
    (void)settle<M>(ok ? out : Int(0), a, b);
    return ok;
}
// the value forms (a divisor that cannot be 0: the compiler's form for a constant one)
template <unsigned M> SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int floordiv(Int a, Int b)
{
    Int r;
    (void)own::floordiv<M>(a, b, r);
    return r;
}
template <unsigned M> SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int mod(Int a, Int b)
{
    Int r;
    (void)own::mod<M>(a, b, r);
    return r;
}
}  // namespace own

// The ends of what only counts: 61 bits, so that a little more or less, or a sum of two, is a small int with no test.
inline constexpr std::int64_t counted_least = -(std::int64_t{1} << 61);
inline constexpr std::int64_t counted_most = (std::int64_t{1} << 61) - 1;

// n + by, a counter's next value: a field into which the program stores constants, and which it changes by constants
// alone, is held as a small int without a proof that it stays one (docs/design/program-ranges.md), so the program stops
// where it would not. By is a constant of the program, of at most 256.
SNAKEHEAD_INLINE std::int64_t counted(std::int64_t n, std::int64_t by, const char* field)
{
    if (by >= 0 ? n > counted_most - by : n < counted_least - by) [[unlikely]]
        detail::counted_out(field);
    return n + by;
}

// n, a step already made in 64 bits from a value that is a small int, where it goes to a parameter, a result or a field that
// is held as one: tested at both ends
SNAKEHEAD_INLINE std::int64_t counted_to(std::int64_t n, const char* place)
{
    if (n > counted_most || n < counted_least) [[unlikely]]
        detail::counted_out(place);
    return n;
}

// + - * of two machine integers whose result may leave 64 bits but not 128 (I2 proved that:
// docs/design/integers.md section 3): in 64 bits with an overflow test, and in 128 only where that
// fails.
SNAKEHEAD_INLINE Int add64(std::int64_t a, std::int64_t b)
{
    std::int64_t r;
    if (detail::word_add(a, b, r)) [[likely]]
        return Int(r);
    return Int::from_i128(i128(a) + i128(b));
}
SNAKEHEAD_INLINE Int sub64(std::int64_t a, std::int64_t b)
{
    std::int64_t r;
    if (detail::word_sub(a, b, r)) [[likely]]
        return Int(r);
    return Int::from_i128(i128(a) - i128(b));
}
SNAKEHEAD_INLINE Int mul64(std::int64_t a, std::int64_t b)
{
    std::int64_t r;
    if (detail::word_mul(a, b, r)) [[likely]]
        return Int(r);
    return Int::from_i128(i128(a) * i128(b));
}

// The value of an expression of several such operations while it is computed: a machine integer, or,
// from the first result that leaves 64 bits on, any int (its word, a big int that this value alone
// holds). A flag and not a tag says which: it is a constant on the way that stays in 64 bits, so
// that no operation there asks what the one before it gave. The compiler writes one only inside an
// expression that calls nothing (Lexpr.wide_step): a big one is in no slot of the shadow stack.
class Wide {
public:
    SNAKEHEAD_INLINE constexpr Wide(std::int64_t v) : v_(v) {}
    friend SNAKEHEAD_INLINE Wide operator+(Wide a, Wide b)
    {
        std::int64_t r;
        if (!(a.big_ || b.big_)) [[likely]]
            if (detail::word_add(a.v_, b.v_, r)) [[likely]]
                return Wide(r);
        return past(a, b, detail::OwnOp::Add);
    }
    friend SNAKEHEAD_INLINE Wide operator-(Wide a, Wide b)
    {
        std::int64_t r;
        if (!(a.big_ || b.big_)) [[likely]]
            if (detail::word_sub(a.v_, b.v_, r)) [[likely]]
                return Wide(r);
        return past(a, b, detail::OwnOp::Sub);
    }
    friend SNAKEHEAD_INLINE Wide operator*(Wide a, Wide b)
    {
        std::int64_t r;
        if (!(a.big_ || b.big_)) [[likely]]
            if (detail::word_mul(a.v_, b.v_, r)) [[likely]]
                return Wide(r);
        return past(a, b, detail::OwnOp::Mul);
    }
    // a // b and a % b, b above 0
    friend SNAKEHEAD_INLINE Wide floordiv(Wide a, std::int64_t b)
    {
        if (a.big_) [[unlikely]]
            return past_floordiv(a.v_, b);
#if defined(__GNUC__) || defined(__clang__)
        if (__builtin_constant_p(b) && (b & (b - 1)) == 0)   // 2**k: a shift rounds down
            return Wide(a.v_ >> std::countr_zero(static_cast<std::uint64_t>(b)));
#endif
        return Wide(a.v_ / b - (a.v_ % b < 0));
    }
    friend SNAKEHEAD_INLINE Wide mod(Wide a, std::int64_t b) { return Wide(mod64(a, b)); }
    friend SNAKEHEAD_INLINE std::int64_t mod64(Wide a, std::int64_t b)
    {
        if (!a.big_) [[likely]] {
            const std::int64_t r = a.v_ % b;
            return r < 0 ? r + b : r;
        }
        return past_mod(a.v_, b);
    }
    // a quotient that is proven to fit 64 bits
    friend SNAKEHEAD_INLINE std::int64_t floordiv64(Wide a, std::int64_t b) { return floordiv(a, b).v_; }
    explicit SNAKEHEAD_INLINE operator Int() const { return big_ ? Int::of_word(v_) : Int(v_); }
    SNAKEHEAD_RAISES [[nodiscard]] friend SNAKEHEAD_INLINE bool to_float(Wide a, double& out)
    {
        if (!a.big_) [[likely]] {
            out = static_cast<double>(a.v_);
            return true;
        }
        return detail::by_way(out, [&](double& own) { return detail::big_to_float(a.v_, own); });
    }
    SNAKEHEAD_RAISES friend SNAKEHEAD_INLINE double to_float(Wide a)
    {
        double d = 0.0;
        (void)to_float(a, d);
        return d;
    }

private:
    // (bigint.cpp) an operation whose result, or an operand, is past 64 bits: the operands' big ints are given back
    SNAKEHEAD_COLD static Wide past(Wide a, Wide b, detail::OwnOp op) noexcept;
    SNAKEHEAD_COLD static Wide past_floordiv(bigint::word a, std::int64_t b);
    SNAKEHEAD_COLD static std::int64_t past_mod(bigint::word a, std::int64_t b);
    static Wide of(bigint::word w) noexcept;

    std::int64_t v_;     // the value, or the word of a big int
    bool big_ = false;
};
// (named in full by the generated code, which finds no function by its arguments)
Wide floordiv(Wide a, std::int64_t b);
Wide mod(Wide a, std::int64_t b);
std::int64_t mod64(Wide a, std::int64_t b);
std::int64_t floordiv64(Wide a, std::int64_t b);
SNAKEHEAD_RAISES [[nodiscard]] bool to_float(Wide a, double& out);
SNAKEHEAD_RAISES double to_float(Wide a);

// // % << >> on machine integers (C9b, docs/design/integers.md 2.7): operands and result I2
// proved 64-bit, so nothing overflows (-2**63 // -1 is not 64-bit, and a << n that fits has
// n < 64 unless a is 0). Python's floor division and modulo; the shifts' counts past 63 as
// Python's. Two forms, as floordiv's: the value (a divisor or count that cannot fail) and
// f(a, b, out), false with ZeroDivisionError or ValueError pending.
SNAKEHEAD_INLINE constexpr std::int64_t floordiv64(std::int64_t a, std::int64_t b)
{
    const std::int64_t q = a / b;
    return ((a % b != 0) && ((a < 0) != (b < 0))) ? q - 1 : q;
}
SNAKEHEAD_INLINE constexpr std::int64_t mod64(std::int64_t a, std::int64_t b)
{
    if (b == -1)
        return 0;   // -2**63 % -1 traps in C++; the result, 0, is 64-bit
    const std::int64_t r = a % b;
    return (r != 0 && ((r < 0) != (b < 0))) ? r + b : r;
}
SNAKEHEAD_INLINE constexpr std::int64_t abs64(std::int64_t a) { return a < 0 ? -a : a; }
SNAKEHEAD_INLINE constexpr std::int64_t lshift64(std::int64_t a, std::int64_t n)
{
    return n >= 64 ? 0 : static_cast<std::int64_t>(static_cast<std::uint64_t>(a) << n);
}
SNAKEHEAD_INLINE constexpr std::int64_t rshift64(std::int64_t a, std::int64_t n)
{
    return n >= 64 ? (a < 0 ? -1 : 0) : a >> n;
}
// a ** n with n >= 0 where the result is proven 64-bit (C9b): squares on unsigned words, which
// wrap instead of overflowing; a square is taken only while a higher bit of n needs it, so every
// one past |a| <= 1 is at most the result's magnitude, and the result comes out exact.
SNAKEHEAD_INLINE constexpr std::int64_t pow64(std::int64_t a, std::int64_t n)
{
    std::uint64_t r = 1, x = static_cast<std::uint64_t>(a);
    while (n > 0) {
        if (n & 1)
            r *= x;
        n >>= 1;
        if (n > 0)
            x *= x;
    }
    return static_cast<std::int64_t>(r);
}
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool pow64(std::int64_t a, std::int64_t n, std::int64_t& out)
{
    if (n < 0) [[unlikely]] {   // as ipow: CPython's result would be a float
        if (a == 0)
            return raise_kind(FaultKind::ZeroDivisionError, "zero to a negative power"), false;
        return raise_kind(FaultKind::ValueError, "an int to a negative power (CPython gives a float)"), false;
    }
    out = pow64(a, n);
    return true;
}
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool floordiv64(std::int64_t a, std::int64_t b, std::int64_t& out)
{
    if (b == 0) [[unlikely]]
        return raise_zero_division(), false;
    out = floordiv64(a, b);
    return true;
}
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool mod64(std::int64_t a, std::int64_t b, std::int64_t& out)
{
    if (b == 0) [[unlikely]]
        return raise_zero_division(), false;
    out = mod64(a, b);
    return true;
}
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool lshift64(std::int64_t a, std::int64_t n, std::int64_t& out)
{
    if (n < 0) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "negative shift count"), false;
    out = lshift64(a, n);
    return true;
}
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool rshift64(std::int64_t a, std::int64_t n, std::int64_t& out)
{
    if (n < 0) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "negative shift count"), false;
    out = rshift64(a, n);
    return true;
}

// a ** n for a constant n >= 0 (the only int power the compiler allows: CPython's result is a
// float for a negative n). Squares only while a higher bit needs them; exact.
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
// ZeroDivisionError).
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool ipow(Int a, Int n, Int& out)
{
    if (n.sign() < 0) [[unlikely]] {
        if (a == Int(0))
            return raise_kind(FaultKind::ZeroDivisionError, "zero to a negative power"), false;
        return raise_kind(FaultKind::ValueError, "an int to a negative power (CPython gives a float)"), false;
    }
    out = n.is_small() ? ipow(a, n.value()) : Int::of_word(bigint::pow(a.word(), n.word()));
    return true;
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int ipow(Int a, Int n)
{
    Int r;
    (void)ipow(a, n, r);
    return r;
}

// A bound of a slice: an int, or omitted (None, written nullptr), whose meaning depends on
// the step's sign. A big one is clamped to 64 bits, which the slice clamps further.
struct Bound {
    inline Bound(std::nullptr_t) {}
    inline Bound(Int i) : given(true), value(i.clamped()) {}
    inline Bound(std::int64_t i) : given(true), value(i) {}
    inline Bound(int i) : given(true), value(i) {}
    bool given = false;
    std::int64_t value = 0;
};

// The positions a slice [start:stop:step] takes of a sequence of length n, as CPython's
// PySlice_Unpack and PySlice_AdjustIndices compute them: the first, the step and the count.
// The step is not zero (step_ok).
struct SliceRange {
    std::int64_t start, step, count;
};
SliceRange slice_range(Bound start, Bound stop, Int step, std::int64_t n);
// Whether a slice's step may be used: zero is a ValueError, left pending
[[nodiscard]] SNAKEHEAD_INLINE bool step_ok(Int step)
{
    if (step != Int(0)) [[likely]]
        return true;
    raise_kind(FaultKind::ValueError, "slice step cannot be zero");
    return false;
}

// a << n and a >> n: a negative count is a ValueError, as CPython raises; exact.
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool lshift(Int a, Int n, Int& out)
{
    if (n.sign() < 0) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "negative shift count"), false;
    if (a.is_small() && n.is_small()) [[likely]] {
        const std::int64_t x = a.value(), k = n.value();
        if (x == 0) {
            out = a;
            return true;
        }
        if (k < 62) {
            const auto r = static_cast<std::int64_t>(static_cast<std::uint64_t>(x) << k);
            if ((r >> k) == x && bigint::fits_small(r)) {
                out = Int::of_word(bigint::from_small(r));
                return true;
            }
        }
    }
    out = Int::of_word(detail::big_lshift(a.word(), n.word()));
    return !raised();   // (a count past what memory holds)
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int lshift(Int a, Int n)
{
    Int r;
    (void)lshift(a, n, r);
    return r;
}

// (a << n) & mask where the mask is not negative (the compiler writes it for a constant mask:
// `(x << 13) & 0xFFFFFFFF`, how Python code keeps a shift to 32 bits): the mask's bits are
// among the low 63, which come from a's low 64 bits alone, so no big integer is made.
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool lshift_masked(Int a, Int n, std::int64_t mask, Int& out)
{
    if (n.sign() < 0) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "negative shift count"), false;
    out = !n.is_small() || n.value() >= 63 ? Int(0)
                                           : Int(static_cast<std::int64_t>((a.low_bits() << n.value()) & static_cast<std::uint64_t>(mask)));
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
    if (n.sign() < 0) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "negative shift count"), false;
    if (a.is_small() && n.is_small()) [[likely]] {
        const std::int64_t x = a.value(), k = n.value();
        out = Int::of_word(bigint::from_small(k >= 63 ? (x < 0 ? -1 : 0) : x >> k));
        return true;
    }
    if (!n.is_small()) {   // a count past 2**62: every bit of any int shifted out
        out = Int(a.sign() < 0 ? -1 : 0);
        return true;
    }
    out = Int::of_word(bigint::rshift(a.word(), n.word()));
    return true;
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int rshift(Int a, Int n)
{
    Int r;
    (void)rshift(a, n, r);
    return r;
}

#else   // SNAKEHEAD_INT_BITS 64 or 32: a fixed size that wraps

namespace detail {
#if SNAKEHEAD_INT_BITS == 32
using int_word = std::int32_t;
using int_uword = std::uint32_t;
#else
using int_word = std::int64_t;
using int_uword = std::uint64_t;
#endif
}  // namespace detail

class Int {
public:
    constexpr Int() = default;
    // Assigned only as a variable, never as a temporary: a container gives an element as a
    // value, and xs[i] = v on it would store nothing (set() stores; SPEC.md 5.3 T7).
    Int(const Int&) = default;
    Int(Int&&) = default;
    Int& operator=(const Int&) & = default;
    Int& operator=(Int&&) & = default;
    Int& operator=(const Int&) && = delete;
    Int& operator=(Int&&) && = delete;
#if SNAKEHEAD_INT_BITS == 32
    // From 64 bits only where the code says what becomes of a value past 32: wrapped(v), or
    // fit(v), whose value must fit; this one is for a value known to.
    inline constexpr explicit Int(std::int64_t v) : v_(static_cast<detail::int_word>(v)) {}
#else
    inline constexpr Int(std::int64_t v) : v_(v) {}
#endif
    // v's low bits, as many as an int has
    static SNAKEHEAD_INLINE constexpr Int wrapped(std::int64_t v) { return Int(v); }
    // v itself; a fatal error where an int does not hold it
    static SNAKEHEAD_INLINE constexpr Int fit(Int v) { return v; }   // (a host function that returns an Int)
    static SNAKEHEAD_INLINE constexpr Int fit(std::int64_t v)
    {
        if constexpr (sizeof(detail::int_word) < sizeof v)
            if (v != static_cast<detail::int_word>(v)) [[unlikely]]
                detail::int_too_small();
        return Int(v);
    }
    // No silent float to int: int(x) is snakehead::to_int, which checks the range.
    template <class F>
        requires std::is_floating_point_v<F>
    Int(F) = delete;
    inline constexpr Int(int v) : v_(v) {}
    // Another signed integer type of the int's size or smaller: on a 32-bit ARM target std::int32_t is a
    // long, neither int nor std::int64_t, which would make Int(std::int32_t) ambiguous.
    template <class T>
        requires(std::is_integral_v<T> && std::is_signed_v<T> && !std::is_same_v<T, int> && !std::is_same_v<T, std::int64_t>
                 && sizeof(T) <= sizeof(detail::int_word))
    inline constexpr Int(T v) : v_(static_cast<detail::int_word>(v)) {}
    // unsigned long where long is not std::int64_t (arm-none-eabi; Windows): exact, so not
    // ambiguous between the two above.
#if SNAKEHEAD_INT_BITS == 64
    template <class L>
        requires(std::is_same_v<L, unsigned long> && !std::is_same_v<long, std::int64_t>)
    inline constexpr Int(L v) : v_(static_cast<std::int64_t>(v)) {}
#endif
    inline constexpr std::int64_t value() const { return v_; }
    // (the word's interface, for code written once for both: every value is small here)
    static inline Int from_u64(std::uint64_t v)
    {
        if (v > static_cast<std::uint64_t>(detail::word_max)) [[unlikely]]
            detail::int_too_small();
        return Int(static_cast<std::int64_t>(v));
    }
    static inline constexpr Int of_size(std::size_t n) { return fit(static_cast<std::int64_t>(n)); }
    inline constexpr detail::int_word word() const { return v_; }
    inline constexpr bool is_small() const { return true; }
    inline std::int64_t clamped() const { return v_; }
    inline std::uint64_t low_bits() const { return static_cast<std::uint64_t>(v_); }
    inline int sign() const { return (v_ > 0) - (v_ < 0); }

    // + - * wrap modulo 2**N, as iN does (specification 3.3): computed on
    // unsigned bits and converted back, which keeps the low bits (C++20), so no signed
    // overflow (undefined in C++) is ever evaluated.
    friend SNAKEHEAD_INLINE constexpr Int operator+(Int a, Int b) { return wrap(bits(a.v_) + bits(b.v_)); }
    friend SNAKEHEAD_INLINE constexpr Int operator-(Int a, Int b) { return wrap(bits(a.v_) - bits(b.v_)); }
    friend SNAKEHEAD_INLINE constexpr Int operator*(Int a, Int b) { return wrap(bits(a.v_) * bits(b.v_)); }
    // n * 0: the literal 0 is also a null pointer constant, which converts to a str (s * n) or a
    // list handle (xs * n) as well as to an Int; an exact match for an int ends the ambiguity. For an
    // int alone: C++ would narrow a std::int64_t to the parameter (xs[0] *= 2**40).
    friend SNAKEHEAD_INLINE Int operator*(Int a, std::same_as<int> auto b) { return a * Int(b); }
    friend SNAKEHEAD_INLINE Int operator*(std::same_as<int> auto a, Int b) { return Int(a) * b; }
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
            return wrap(bits(a.v_) % bits(b.v_));
        if (b.v_ == -1)
            return 0;
        const detail::int_word m = a.v_ % b.v_;
        return of((m != 0 && ((m < 0) != (b.v_ < 0))) ? m + b.v_ : m);
    }
    // & | ^ ~ never overflow (two's complement agrees with Python's infinite one here)
    friend constexpr Int operator&(Int a, Int b) { return of(a.v_ & b.v_); }
    friend constexpr Int operator|(Int a, Int b) { return of(a.v_ | b.v_); }
    friend constexpr Int operator^(Int a, Int b) { return of(a.v_ ^ b.v_); }
    friend constexpr Int operator~(Int a) { return of(~a.v_); }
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
    static SNAKEHEAD_INLINE constexpr detail::int_uword bits(detail::int_word v) { return static_cast<detail::int_uword>(v); }
    static SNAKEHEAD_INLINE constexpr Int of(detail::int_word v)
    {
        Int i;
        i.v_ = v;
        return i;
    }
    static SNAKEHEAD_INLINE constexpr Int wrap(detail::int_uword v) { return of(static_cast<detail::int_word>(v)); }

    detail::int_word v_ = 0;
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
    // (the remainder from the quotient: a small core's division is a call)
    const detail::int_word x = a.word(), y = b.word(), q = x / y, r = x - q * y;
    out = Int(static_cast<detail::int_word>(r != 0 && ((x < 0) != (y < 0)) ? q - 1 : q));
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
// is a float for a negative n), wrapped modulo 2**N as every product is. Squares only while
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
// The step is not zero (step_ok).
struct SliceRange {
    std::int64_t start, step, count;
};
SliceRange slice_range(Bound start, Bound stop, Int step, std::int64_t n);
// Whether a slice's step may be used: zero is a ValueError, left pending
[[nodiscard]] SNAKEHEAD_INLINE bool step_ok(Int step)
{
    if (step.value() != 0) [[likely]]
        return true;
    raise_kind(FaultKind::ValueError, "slice step cannot be zero");
    return false;
}

// a << n and a >> n: a negative count is a ValueError, as CPython raises (not an overflow);
// << keeps the low N bits, so a count of N or more leaves none; >> by N - 1 or more leaves the
// sign.
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool lshift(Int a, Int n, Int& out)
{
    if (n.value() < 0) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "negative shift count"), false;
    out = Int(n.word() >= SNAKEHEAD_INT_BITS ? detail::int_word(0)
                                             : static_cast<detail::int_word>(static_cast<detail::int_uword>(a.word()) << n.word()));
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
// among the low N - 1, and those of a << n are the same whether or not the whole of it fits N
// bits, so this is CPython's value for every a (where the wrapped lshift would differ from
// CPython's unbounded one, the mask hides it); a count of N - 1 or more leaves none of them set.
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool lshift_masked(Int a, Int n, std::int64_t mask, Int& out)
{
    if (n.value() < 0) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "negative shift count"), false;
    out = Int(n.word() >= SNAKEHEAD_INT_BITS - 1
                  ? detail::int_word(0)
                  : static_cast<detail::int_word>((static_cast<detail::int_uword>(a.word()) << n.word())
                                                  & static_cast<detail::int_uword>(mask)));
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
    out = Int(static_cast<detail::int_word>(n.word() >= SNAKEHEAD_INT_BITS - 1 ? (a.word() < 0 ? -1 : 0) : a.word() >> n.word()));
    return true;
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int rshift(Int a, Int n)
{
    Int r;
    (void)rshift(a, n, r);
    return r;
}

#endif   // SNAKEHEAD_BIGINT

namespace detail {
// A 64-bit hash as the program sees it: with an int of 32 bits its low 32, never -1. (Dicts and sets keep
// the 64 bits.)
// (hash_seen_word as a machine integer: past 2**62 an Int of any size is an object)
constexpr std::int64_t hash_seen_word(std::int64_t h)
{
    if constexpr (word_bits == 32)
        return static_cast<std::int32_t>(h) == -1 ? -2 : static_cast<std::int32_t>(h);
    return h;
}
inline Int hash_seen(std::int64_t h) { return Int(hash_seen_word(h)); }
}  // namespace detail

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
#if SNAKEHEAD_BIGINT
namespace detail {
// a big int against a u64 (or a narrower fixed width) or a float
inline int cmp3_big_(Int a, std::uint64_t b) { return bigint::compare_u64(a.word(), b); }
inline int cmp3_big_(Int a, double d) { return bigint::compare_double(a.word(), d); }
}  // namespace detail
#endif
// int.bit_length(): the bits of abs(x), 0 for 0 (a bool's as its int's).
inline Int int_bit_length(Int x)
{
#if SNAKEHEAD_BIGINT
    if (!x.is_small()) [[unlikely]]
        return Int(bigint::bit_length(x.word()));
#endif
    const std::int64_t v = x.value();
    // the magnitude as unsigned: the most negative int's is 2**63
    const std::uint64_t m = v < 0 ? std::uint64_t{0} - static_cast<std::uint64_t>(v) : static_cast<std::uint64_t>(v);
    return Int(static_cast<std::int64_t>(std::bit_width(m)));
}
// int.bit_count(): the ones of abs(x) in binary.
inline Int int_bit_count(Int x)
{
#if SNAKEHEAD_BIGINT
    if (!x.is_small()) [[unlikely]]
        return Int(bigint::bit_count(x.word()));
#endif
    const std::int64_t v = x.value();
    const std::uint64_t m = v < 0 ? std::uint64_t{0} - static_cast<std::uint64_t>(v) : static_cast<std::uint64_t>(v);
    return Int(static_cast<std::int64_t>(std::popcount(m)));
}

// A u64, or an int's 64 bits (dynamic code compares those too): a negative one by its magnitude.
template <class T>
SNAKEHEAD_INLINE int cmp3_int_float_(T v, double d)
{
    if constexpr (std::is_signed_v<T>) {
        if (v < 0) {
            const int r = cmp3_u64_float_(std::uint64_t{0} - static_cast<std::uint64_t>(v), -d);
            return r == 2 ? 2 : -r;
        }
    }
    return cmp3_u64_float_(static_cast<std::uint64_t>(v), d);
}
template <class A, class B>
SNAKEHEAD_INLINE int cmp3_(A a0, B b0)
{
#if SNAKEHEAD_BIGINT
    if constexpr (std::is_same_v<A, Int> && !std::is_same_v<B, Int>) {
        if (!a0.is_small()) [[unlikely]]
            return detail::cmp3_big_(a0, b0);
    } else if constexpr (std::is_same_v<B, Int> && !std::is_same_v<A, Int>) {
        if (!b0.is_small()) [[unlikely]] {
            const int r = detail::cmp3_big_(b0, a0);
            return r == 2 ? 2 : -r;
        }
    }
#endif
    const auto a = cmp_operand_(a0);
    const auto b = cmp_operand_(b0);
    if constexpr (std::is_floating_point_v<decltype(b)>) {
        return cmp3_int_float_(a, b);
    } else if constexpr (std::is_floating_point_v<decltype(a)>) {
        const int r = cmp3_int_float_(b, a);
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
#if SNAKEHEAD_BIGINT
// float(i), and whether a float holds it: the OverflowError "int too large to convert to float" is pending
// where none does
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool to_float(Int i, double& out)
{
    if (i.is_small()) [[likely]] {
        out = static_cast<double>(i.value());
        return true;
    }
    return detail::by_way(out, [&](double& own) { return detail::big_to_float(i.word(), own); });
}
// (0.0 with the error pending: for a caller that tests raised())
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double to_float(Int i)
{
    double d = 0.0;
    (void)to_float(i, d);
    return d;
}
#else
[[nodiscard]] SNAKEHEAD_INLINE bool to_float(Int i, double& out)
{
    out = static_cast<double>(i.value());
    return true;
}
inline double to_float(Int i) { return static_cast<double>(i.value()); }
#endif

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
    if (b == Int(0)) [[unlikely]]
        return raise_zero_division(), false;
#if SNAKEHEAD_BIGINT
    if (!a.is_small() || !b.is_small()) [[unlikely]] {
        return detail::by_way(out, [&](double& own) { return detail::big_truediv(a.word(), b.word(), own); });   // (OverflowError past a float's range)
    }
#endif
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
    if (b == Int(0)) [[unlikely]]
        return raise_zero_division(), 0.0;
#if SNAKEHEAD_BIGINT
    if (double r = 0.0; !b.is_small()) [[unlikely]]
        return (void)detail::big_truediv(bigint::from_u64(a), b.word(), r), r;
#endif
    return detail::truediv_magnitudes(a, detail::magnitude_(b.value()), b.value() < 0);
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double truediv_int_u64(Int a, std::uint64_t b)
{
    if (b == 0) [[unlikely]]
        return raise_zero_division(), 0.0;
#if SNAKEHEAD_BIGINT
    if (double r = 0.0; !a.is_small()) [[unlikely]]
        return (void)detail::big_truediv(a.word(), bigint::from_u64(b), r), r;
#endif
    return detail::truediv_magnitudes(detail::magnitude_(a.value()), b, a.value() < 0);
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double truediv_u64(std::uint64_t a, std::uint64_t b)
{
    if (b == 0) [[unlikely]]
        return raise_zero_division(), 0.0;
    return detail::truediv_magnitudes(a, b, false);
}

// ... of integers of 64 bits or fewer, an i64 or a u32 beside an int of 32 bits
template <class A, class B>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double truediv_wide(A a, B b)
{
    const std::int64_t x = cmp_operand_(a), y = cmp_operand_(b);
    if (y == 0) [[unlikely]]
        return raise_zero_division(), 0.0;
    return detail::truediv_magnitudes(detail::magnitude_(x), detail::magnitude_(y), (x < 0) != (y < 0));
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
// The C library's pow(). The C++ compiler has rules of its own where it knows an operand, whose last digit is another at times: x * x for
// pow(x, 2.0), 1.0 / x for pow(x, -1.0), exp2(x) for pow(2.0, x). So it is not told.
SNAKEHEAD_INLINE double library_pow(double a, double b)
{
#if defined(__clang__) || defined(__GNUC__)
    __asm__("" : "+m"(a), "+m"(b));
    return std::pow(a, b);
#else
    const volatile double x = a, y = b;
    return std::pow(x, y);
#endif
}
// a ** 2.0 as the C library's pow() gives it, for where a compiler saw that the exponent is 2: pow() itself does not ask. glibc's is off by less than 0.55 of the last place, so where the exact square is not near
// the middle of two doubles that is a * a: its error, computed exactly, says so (about nine of ten). Another library's: its own.
SNAKEHEAD_INLINE double squared(double a)
{
#if defined(__GLIBC__) && (defined(__x86_64__) || defined(__aarch64__))
    const double r = a * a;
#if defined(__FP_FAST_FMA) || defined(__aarch64__)
    const double e = std::fma(a, a, -r);
#else
    const double c = 134217729.0 * a, high = c - (c - a), low = a - high;
    const double e = ((high * high - r) + 2.0 * high * low) + low * low;
#endif
    const double unit = std::bit_cast<double>(std::bit_cast<std::uint64_t>(r) & 0x7ff0000000000000ull) * 0x1p-52;
    if (std::fabs(e) < 0.44 * unit && r > 1e-280 && r < 1e280) [[likely]]
        return r;
#endif
    return library_pow(a, 2.0);
}

SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool fpow(double a, double b, double& out)
{
    if (a == 0.0 && b < 0.0 && std::isfinite(b)) [[unlikely]]   // (to minus infinity: inf)
        return raise_kind(FaultKind::ZeroDivisionError, "zero to a negative power"), false;
    const double r = library_pow(a, b);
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
// ... where the exponent is a constant 2
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool fsquare(double a, double& out)
{
    const double r = squared(a);
    if (std::isinf(r) && std::isfinite(a)) [[unlikely]]
        return raise_float_range(), false;
    out = r;
    return true;
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double fsquare(double a)
{
    double r = 0.0;
    (void)fsquare(a, r);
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

#if SNAKEHEAD_BIGINT
namespace detail {
SNAKEHEAD_INLINE int compare_exact(Int i, double d) { return i.is_small() ? compare_exact(i.value(), d) : bigint::compare_double(i.word(), d); }
}  // namespace detail
// Int against double, exactly (9007199254740993 == 9007199254740992.0 is False).
SNAKEHEAD_INLINE bool operator==(Int a, double b) { return detail::compare_exact(a, b) == 0; }
SNAKEHEAD_INLINE bool operator!=(Int a, double b) { return detail::compare_exact(a, b) != 0; }
SNAKEHEAD_INLINE bool operator<(Int a, double b) { return detail::compare_exact(a, b) == -1; }
SNAKEHEAD_INLINE bool operator<=(Int a, double b)
{
    const int c = detail::compare_exact(a, b);
    return c == -1 || c == 0;
}
SNAKEHEAD_INLINE bool operator>(Int a, double b) { return detail::compare_exact(a, b) == 1; }
SNAKEHEAD_INLINE bool operator>=(Int a, double b)
{
    const int c = detail::compare_exact(a, b);
    return c == 1 || c == 0;
}
#else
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
#endif
SNAKEHEAD_INLINE bool operator==(double a, Int b) { return b == a; }
SNAKEHEAD_INLINE bool operator!=(double a, Int b) { return b != a; }
SNAKEHEAD_INLINE bool operator<(double a, Int b) { return b > a; }
SNAKEHEAD_INLINE bool operator<=(double a, Int b) { return b >= a; }
SNAKEHEAD_INLINE bool operator>(double a, Int b) { return b < a; }
SNAKEHEAD_INLINE bool operator>=(double a, Int b) { return b <= a; }

// An int argument of a host function, as the std::int64_t the host takes (generated code, before
// host_call; docs/design/integers.md section 6): one past 64 bits is an OverflowError, reported
// as a host's own (snakehead_host_fault), and host_call then does not enter the function.
namespace detail {
SNAKEHEAD_COLD void host_arg_too_big();
}
#if SNAKEHEAD_BIGINT
SNAKEHEAD_INLINE std::int64_t host_int(Int n)
{
    if (n.is_small()) [[likely]]
        return bigint::small_value(n.word());
    std::int64_t v = 0;
    if (!bigint::to_i64(n.word(), v)) [[unlikely]]
        detail::host_arg_too_big();
    return v;
}
#else
SNAKEHEAD_INLINE std::int64_t host_int(Int n) { return n.value(); }
#endif

// An int a host function gave: one that the program's int (--int 32) does not hold is an OverflowError,
// pending as what the host raises is.
SNAKEHEAD_INLINE Int host_int_result(Int v) { return v; }
SNAKEHEAD_INLINE Int host_int_result(std::int64_t v)
{
#if SNAKEHEAD_INT_BITS == 32
    if (v != static_cast<detail::int_word>(v)) [[unlikely]] {
        raise_kind(FaultKind::OverflowError, "a host's int does not fit in 32 bits");
        return Int();
    }
#endif
    return Int(v);
}

// The index of a host container (o[i], a host class's __getitem__): host_index converts it before
// host_call, as host_int does, with a list's IndexError for an int past 64 bits; host_in_range puts
// i in 0 <= i < n inside the call, a negative one counted from the end, or reports a list's IndexError
// as a host's own and answers false.
namespace detail {
SNAKEHEAD_COLD void host_index_too_big();
SNAKEHEAD_COLD void host_index_out_of_range();
}
#if SNAKEHEAD_BIGINT
SNAKEHEAD_INLINE std::int64_t host_index(Int n)
{
    if (n.is_small()) [[likely]]
        return bigint::small_value(n.word());
    std::int64_t v = 0;
    if (!bigint::to_i64(n.word(), v)) [[unlikely]]
        detail::host_index_too_big();
    return v;
}
#else
SNAKEHEAD_INLINE std::int64_t host_index(Int n) { return n.value(); }
#endif
SNAKEHEAD_INLINE bool host_in_range(std::int64_t& i, std::int64_t n)
{
    if (i < 0)
        i += n;
    if (i >= 0 && i < n) [[likely]]
        return true;
    detail::host_index_out_of_range();
    return false;
}

// The range-assertion build (snakehead build -X assert-ranges, docs/design/integers.md C9b): each
// operation the compiler computes as a std::int64_t because I2 proved its range is computed as
// an int instead and checked against that range here, a fault naming the line where it does not
// hold (a wrong proof). The soundness test of the range rules.
namespace detail {
[[noreturn]] SNAKEHEAD_COLD void range_unsound(Int v, std::int64_t lo, std::int64_t hi, int line);
}
SNAKEHEAD_INLINE std::int64_t proven(Int v, std::int64_t lo, std::int64_t hi, int line)
{
    if (!(v >= lo && v <= hi)) [[unlikely]]
        detail::range_unsound(v, lo, hi, line);
    return v.value();
}

// The same for what relations between values proved (docs/design/relations.md): an index inside
// its container from the start (proven_at) or from either end (proven_wrap), a container that is
// not empty, a divisor that is not 0, a shift's count that is not negative. `xs` is a list, a str,
// a bytes or a bytearray.
template <class C>
SNAKEHEAD_INLINE auto proven_at(const C& xs, Int i, int line)
{
    return xs.unchecked(proven(i, 0, xs.size().value() - 1, line));
}
template <class C>
SNAKEHEAD_INLINE auto proven_wrap(const C& xs, Int i, int line)
{
    const std::int64_t n = xs.size().value();
    return xs[Int(proven(i, -n, n - 1, line))];
}
template <class C, class T>
SNAKEHEAD_INLINE void proven_set(const C& xs, Int i, T value, int line)
{
    xs.set_unchecked(proven(i, 0, xs.size().value() - 1, line), std::move(value));
}
template <class C>
SNAKEHEAD_INLINE const C& proven_filled(const C& xs, int line)
{
    proven(xs.size(), 1, std::int64_t{1} << 62, line);
    return xs;
}
template <class T>
SNAKEHEAD_INLINE T proven_nonzero(T v, int line)
{
    if (v == T(0)) [[unlikely]]
        detail::range_unsound(Int(0), 1, 1, line);
    return v;
}
template <class T>
SNAKEHEAD_INLINE T proven_count(T v, int line)
{
    if (v < T(0)) [[unlikely]]
        detail::range_unsound(Int(-1), 0, std::int64_t{1} << 62, line);
    return v;
}

namespace detail {
// An int that is not small, where it fits 64 bits all the same; else false, with the error pending
#if SNAKEHEAD_BIGINT
SNAKEHEAD_COLD bool big_value_fits(Int v, std::int64_t& out, FaultKind kind, const char* why);
SNAKEHEAD_INLINE bool big_fits(Int v, std::int64_t& out, FaultKind kind, const char* why)
{
    return by_way(out, [&](std::int64_t& own) { return big_value_fits(v, own, kind, why); });
}
#else
SNAKEHEAD_INLINE bool big_fits(Int, std::int64_t&, FaultKind, const char*) { return false; }   // (every int is small)
#endif
// The place an index names, a machine integer as it is; false for an int past 64 bits, its IndexError
// pending (Int::index() of the forms that say whether they failed: list::item and the others)
template <std::signed_integral I>
SNAKEHEAD_INLINE bool index_fits(I index, std::int64_t& at)
{
    at = index;
    return true;
}
SNAKEHEAD_INLINE bool index_fits(Int index, std::int64_t& at)
{
    if (index.is_small()) [[likely]] {
        at = index.value();
        return true;
    }
    return big_fits(index, at, FaultKind::IndexError, "cannot fit 'int' into an index-sized integer");
}
// The item of n that a place names, a negative one from the end; false outside. A place from the start is found
// by the one comparison.
SNAKEHEAD_INLINE bool placed(std::int64_t at, std::int64_t n, std::int64_t& i)
{
    i = at;
    if (static_cast<std::uint64_t>(at) < static_cast<std::uint64_t>(n)) [[likely]]
        return true;
    if (at >= 0)
        return false;
    i = at + n;
    return i >= 0;
}
// Whether a container of n items has one at a place, and whether a number divides: asked before the operation where a
// try's clause cannot tell its exception from a jump (branch: docs/design/exceptions.md)
template <class I>
SNAKEHEAD_INLINE bool in_reach(I index, std::int64_t n)
{
    std::int64_t at, i;
    if constexpr (std::is_same_v<I, Int>) {
        if (!index.is_small()) [[unlikely]]
            return false;
        at = index.value();
    } else {
        at = static_cast<std::int64_t>(index);
    }
    return placed(at, n, i);
}
// ... an argument (a place in a list, a width), and a repeat count (s * n, bytes(n)): OverflowError with
// CPython's text for a Py_ssize_t, and for an index
SNAKEHEAD_INLINE bool value_fits(Int v, std::int64_t& out)
{
    if (v.is_small()) [[likely]] {
        out = v.value();
        return true;
    }
    return big_fits(v, out, FaultKind::OverflowError, "Python int too large to convert to C ssize_t");
}
SNAKEHEAD_INLINE bool count_fits(Int v, std::int64_t& out)
{
    if (v.is_small()) [[likely]] {
        out = v.value();
        return true;
    }
    return big_fits(v, out, FaultKind::OverflowError, "cannot fit 'int' into an index-sized integer");
}
}  // namespace detail

}  // namespace snakehead

// The int's size for the linker: a name that says it, which the runtime defines (core.cpp) and each object of
// the header form refers to, so that a runtime or a host library compiled for another size does not link.
// (Not in the module form, whose main has a static_assert, nor on a microcontroller, whose build compiles
// everything at once.)
#if defined(SNAKEHEAD_NO_MODULES) && !defined(SNAKEHEAD_MCU)
#if SNAKEHEAD_INT_BITS == 0
#define SNAKEHEAD_INT_SIZE_NAME snakehead_int_is_of_any_size
#elif SNAKEHEAD_INT_BITS == 64
#define SNAKEHEAD_INT_SIZE_NAME snakehead_int_has_64_bits
#else
#define SNAKEHEAD_INT_SIZE_NAME snakehead_int_has_32_bits
#endif
extern "C" const char SNAKEHEAD_INT_SIZE_NAME;
#if defined(_MSC_VER)
#if defined(SNAKEHEAD_VM_EMBEDDED)   // (a VM beside a program's own runtime, each with its ints and threads: a check of its own)
#define SNAKEHEAD_INT_CHECK "snakehead_vm int"
#else
#define SNAKEHEAD_INT_CHECK "snakehead int"
#endif
#if SNAKEHEAD_INT_BITS == 0
#pragma detect_mismatch(SNAKEHEAD_INT_CHECK, "of any size")
#elif SNAKEHEAD_INT_BITS == 64
#pragma detect_mismatch(SNAKEHEAD_INT_CHECK, "64 bits")
#else
#pragma detect_mismatch(SNAKEHEAD_INT_CHECK, "32 bits")
#endif
#else
#if defined(__ELF__) && defined(__has_attribute)
#if __has_attribute(retain)
[[gnu::retain]]   // (or --gc-sections drops it, and with it the check)
#endif
#endif
[[gnu::used]] static const char* const snakehead_int_size_wanted = &SNAKEHEAD_INT_SIZE_NAME;
#endif
#endif
