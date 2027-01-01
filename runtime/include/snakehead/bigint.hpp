// SPDX-License-Identifier: MIT AND PSF-2.0
// Snakehead runtime, bigint: Python's int of any size (docs/design/integers.md, task I1), as the
// library behind the slow paths of the tagged int word. Included by snakehead.hpp after core.hpp.
//
// snakehead::Int is the word below (int.hpp, SNAKEHEAD_BIGINT 1, the default), whose slow paths
// call it; with SNAKEHEAD_BIGINT 0 (int = "native") Int is 64 bits that wrap (SPEC.md 3.3, 8.1 item
// 20) and nothing calls it. The library builds either way.
//
// The word (design note, section 1): 64 bits on every target.
//
//   bit 0 == 0             a small integer: the word is the value * 2      -2**62 ... 2**62 - 1
//   (word & 3) == 1        a big integer: the word is its Big's address + 1
//   word == 3, word == 7   False, True: a bool held where an int is expected
//
// One form per value: a result in the small range is always the small word, so a Big is never in
// that range. Every function here takes and returns words; a bool operand reads as 0 or 1.
// A big integer is a Big on the collector's heap: a sign and a magnitude in 30-bit digits, as
// CPython keeps them, and immortal nowhere (every one is the collector's; eager freeing waits for
// its own design, section 7, so there is no `own` argument).
//
// The operations are the core's (snakehead/core/bigint.hpp, runtime/src/core_bigint.cpp): int.hpp
// calls it where nothing can raise, bigint.cpp where a status becomes an exception.
//
// The algorithms are adapted from CPython 3.14's Objects/longobject.c (core_bigint.cpp says which):
// Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
// Agreement, with the rest of CPython's LICENSE (snakehead/runtime/LICENSE-CPYTHON).
//
// Errors are the returning form (exceptions.hpp): a function marked SNAKEHEAD_RAISES leaves the
// exception pending and returns a zero word (or 0, an empty string) that nobody reads. +, -, *,
// the bit operations, unary minus, abs and the comparisons cannot raise: their one failure is
// the heap running out, the fatal error (4.4).
#pragma once

SNAKEHEAD_EXPORT namespace snakehead::bigint {

using word = std::int64_t;
using digit = std::uint32_t;        // 30 bits used, as CPython's digit
using twodigits = std::uint64_t;
using stwodigits = std::int64_t;

inline constexpr int shift = 30;
inline constexpr digit digit_base = digit{1} << shift;
inline constexpr digit digit_mask = digit_base - 1;

// The word's constants and tests (small_min, is_small, from_small, ...) are int.hpp's, which
// snakehead::Int is built on.

// A big integer: the collector's header, the digits it has room for, the signed digit count
// (negative for a negative value; never zero), then the digits, least significant first.
struct Big : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    std::uint32_t capacity = 0;
    std::int32_t size = 0;
    inline digit* digits() { return reinterpret_cast<digit*>(this + 1); }
    inline const digit* digits() const { return reinterpret_cast<const digit*>(this + 1); }
};
static_assert(sizeof(Big) % alignof(digit) == 0);

inline Big* big_of(word w) { return reinterpret_cast<Big*>(static_cast<std::uintptr_t>(static_cast<std::uint64_t>(w - 1))); }
inline word word_of(const Big* b) { return static_cast<word>(reinterpret_cast<std::uintptr_t>(b)) + 1; }

// A constant outside the small range (design note section 1, rule 7: a literal, a Final, a
// folded expression such as 2**100): the compiler writes it into the program's data with a
// Big's layout (the header's type, then capacity, size and digits), aligned as a heap cell, so
// that reading it is loading a word. It is outside every heap: the collector's mark ignores
// it (no root, never freed), and no operation writes into a Big it did not make.
// Its fields fall where a Big's do on every target: after the type, capacity and size are packed
// as the derived Big's are (a 32-bit target puts them in the 8-byte header's padding, at 4 and
// 8), and the digits start at sizeof(Big), 16 (constant_int checks both).
template <std::size_t N>
struct alignas(16) Constant {
    const snakehead::gc::Type* type;
    std::uint32_t capacity;
    std::int32_t size;
    alignas(16) digit digits[N];
};

#if SNAKEHEAD_BIGINT
template <std::size_t N>
inline snakehead::Int constant_int(const Constant<N>& k)
{
    static_assert(sizeof(Big) == 16 && alignof(Big) <= 16, "a Constant has a Big's layout");
    static_assert(offsetof(Constant<N>, digits) == sizeof(Big), "a Constant's digits are where a Big's are");
    static_assert(offsetof(Constant<N>, size) == sizeof(void*) + 4, "a Constant's size is where a Big's is");
    return snakehead::Int::of_word(word_of(reinterpret_cast<const Big*>(&k)));
}
}  // namespace snakehead::bigint

SNAKEHEAD_EXPORT namespace snakehead {
// The std::int64_t constant V, past the small ints, where an int of any size goes: its Big, one in the program, which
// reading it does not make
template <std::int64_t V>
inline Int int_constant() noexcept
{
    static_assert(!bigint::fits_small(V));
    constexpr std::uint64_t m = V < 0 ? 0 - static_cast<std::uint64_t>(V) : static_cast<std::uint64_t>(V);
    constexpr std::uint64_t low = (std::uint64_t{1} << bigint::shift) - 1;
    static constexpr bigint::Constant<3> k{
        &bigint::Big::gc_type, 3, V < 0 ? -3 : 3,
        {static_cast<bigint::digit>(m & low), static_cast<bigint::digit>((m >> bigint::shift) & low),
         static_cast<bigint::digit>(m >> (2 * bigint::shift))}};
    return bigint::constant_int(k);
}
}  // namespace snakehead

SNAKEHEAD_EXPORT namespace snakehead::bigint {
#endif

// -- making words -------------------------------------------------------------------------

word from_i64(std::int64_t v);
word from_u64(std::uint64_t v);
// A 128-bit two's complement value (hi, lo), as int.hpp's Int::from_i128 passes one past 64 bits.
word from_i128(std::int64_t hi, std::uint64_t lo);
// int(s) and int(s, base) of a value whose digits were checked (ASCII, each below base, no
// sign, prefix, underscore or space: the caller's parser took those): ValueError past 4300
// digits in a base that is not a power of two, with CPython's text, counted before converting.
SNAKEHEAD_RAISES word from_digits(std::string_view digits, int base, bool negative);
word from_bytes(std::string_view data, bool little, bool is_signed);
void to_bytes(word a, bool little, char* out, std::size_t size);   // (a fits: int_to_bytes has looked)
// int(x) of a float: toward zero. OverflowError of an infinity, ValueError of a nan.
SNAKEHEAD_RAISES word from_double(double x);

// -- reading words ------------------------------------------------------------------------

// the value when it fits the type, false otherwise
bool to_i64(word w, std::int64_t& out);
bool to_u64(word w, std::uint64_t& out);
// the low 64 bits of the two's complement: i64(x), u64(x) and the narrower types of any int
std::uint64_t low_bits(word w);
// an index (xs[n]): IndexError "cannot fit 'int' into an index-sized integer" for a big one
SNAKEHEAD_RAISES std::int64_t as_index(word w);
// a count (s * n, [0] * n): OverflowError of the same text for a big one
SNAKEHEAD_RAISES std::int64_t as_count(word w);
int sign(word w);
std::int64_t bit_length(word w);
std::int64_t bit_count(word w);
// gcd(|a|, |b|): Lehmer's algorithm (CPython's _PyLong_GCD)
word gcd(word a, word b);

// -- arithmetic ---------------------------------------------------------------------------

word add(word a, word b);
word sub(word a, word b);
word mul(word a, word b);
// The same, built in a's cell where a is the caller's to overwrite (eager freeing: an owned
// operand, docs/design/integers.md section 7), a big int of the current heap with the capacity
// for the result; otherwise a new one, as add, sub and mul.
word add_into(word a, word b);
word copy(word a);
word sub_into(word a, word b);
word mul_into(word a, word b);
word or_into(word a, word b);
word neg(word a);
word abs(word a);
word invert(word a);   // ~a
// & | ^: two's complement of any width; two bools give a bool, as in CPython
word and_(word a, word b);
word or_(word a, word b);
word xor_(word a, word b);
// // and % rounding toward minus infinity: ZeroDivisionError "division by zero"
SNAKEHEAD_RAISES word floordiv(word a, word b);
SNAKEHEAD_RAISES word mod(word a, word b);
// divmod(a, b): the quotient, and the remainder in *rem
SNAKEHEAD_RAISES word divmod(word a, word b, word* rem);
// ValueError "negative shift count"; a << n of a count beyond 64 bits (a not 0): OverflowError
// "too many digits in integer"; a result the heap cannot hold is the fatal memory error
SNAKEHEAD_RAISES word lshift(word a, word n);
SNAKEHEAD_RAISES word rshift(word a, word n);
// a ** n for n >= 0 (a negative exponent is a float's, the caller's); a result the heap cannot
// hold is the fatal memory error
word pow(word a, word n);
// pow(a, n, m): ValueError "pow() 3rd argument cannot be 0"; a negative n takes the inverse
// (ValueError "base is not invertible for the given modulus")
SNAKEHEAD_RAISES word pow_mod(word a, word n, word m);

// -- comparison, hash, float --------------------------------------------------------------

// -1, 0 or 1
int compare(word a, word b);
// a against a float, exactly: -1, 0 or 1, and 2 when x is a nan (every comparison false)
int compare_double(word a, double x);
// hash(a): CPython's, modulo 2**61 - 1 with the sign of a, -1 made -2
std::int64_t hash(word a);
// float(a): the nearest float, ties to even; false past a float's range
bool fits_double(word a, double& out);
// a / b, correctly rounded: ZeroDivisionError "division by zero", OverflowError "integer
// division result too large for a float"
double truediv(word a, word b);

// -- text ---------------------------------------------------------------------------------

// str(a): ValueError past 4300 digits (the sign not counted), CPython's text
std::string to_decimal(word a);
// hex(a), oct(a), bin(a) for base 16, 8, 2; with prefix false, the digits after the sign only
// (format(a, "x")). No limit.
std::string to_base(word a, int base, bool prefix);

}  // namespace snakehead::bigint
