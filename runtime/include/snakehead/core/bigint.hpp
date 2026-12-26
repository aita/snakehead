// SPDX-License-Identifier: MIT AND PSF-2.0
// The runtime's core: Python's int of any size, as operations on the tagged word
// (docs/design/integers.md; runtime/src/core_bigint.cpp). snakehead/bigint.hpp is its C++ face, and
// says what each operation does.
//
// The word, 64 bits on every target:
//
//   bit 0 == 0             a small integer: the word is the value * 2      -2**62 ... 2**62 - 1
//   (word & 3) == 1        a big integer: the word is its snk_big's address + 1
//   word == 3, word == 7   False, True
//
// A result in the small range is always the small word. An operand is only read, but in the
// ..._into functions. An operation that can fail returns its result beside a snk_status: the word of
// 0 (or 0.0) with an error.
//
// The digit of 30 bits and the limits are those of CPython 3.14's Objects/longobject.c. Copyright
// (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License Agreement,
// with the rest of CPython's LICENSE (snakehead/runtime/LICENSE-CPYTHON).
#pragma once

#include "base.hpp"

extern "C" {

using snk_word = int64_t;
using snk_digit = uint32_t;   // 30 bits used

inline constexpr int snk_digit_bits = 30;
inline constexpr size_t snk_int_max_str_digits = 4300;   // CPython's limit on a conversion to or from decimal text

// A big integer: a cell of the collector's heap (or a constant of the program with the same
// layout, snakehead::bigint::Constant). `type` is the collector's, and the core does not read it.
// The digits, least significant first, start snk_big_header bytes into it on every target.
struct snk_big {
    const void* type;
    uint32_t capacity;   // the digits it has room for
    int32_t size;        // the digits it has, negated for a negative value; never 0
};
inline constexpr size_t snk_big_header = 16;

// A word and whether it was made
struct snk_int_result {
    snk_word value;
    snk_status status;
};
struct snk_int_float {
    double value;
    snk_status status;
};

// -- what it asks of the runtime (base.hpp) ----------------------------------------------------

// A new cell of the current heap with room for `digits` digits, its size 0. It does not return
// when the heap cannot hold it. It frees and moves no cell that a local of the caller names or points
// into: the core holds such cells across it (base.hpp).
snk_big* snk_rt_big_new(size_t digits);
// b, which nothing holds any more, given back.
void snk_rt_big_release(snk_big* b);
// Whether b is a cell of the current heap (not of another, nor a constant).
bool snk_rt_big_owned(const snk_big* b);

// -- making words ----------------------------------------------------------------------------

SNK_OUT snk_word snk_int_from_i64(int64_t v);
SNK_OUT snk_word snk_int_from_u64(uint64_t v);
SNK_OUT snk_word snk_int_from_i128(int64_t hi, uint64_t lo);
// `size` digits at `text`, each checked to be below `base`: SNK_ERR_TOO_MANY_DIGITS.
SNK_OUT snk_int_result snk_int_from_digits(const char* text, size_t size, int base, bool negative);
// int.from_bytes and to_bytes, in time by the size: the bytes from the least significant on (`little`) or from the
// other end. The second writes the low `size` bytes of a's two's complement: the caller has seen that a fits.
SNK_OUT snk_int_result snk_int_from_bytes(const char* data, size_t size, bool little, bool is_signed);
SNK_OUT void snk_int_to_bytes(snk_word a, bool little, char* out, size_t size);
// SNK_ERR_INFINITY, SNK_ERR_NAN.
SNK_OUT snk_int_result snk_int_from_double(double x);

// -- reading words ---------------------------------------------------------------------------

// The value, where it fits the type
struct snk_int_i64 {
    int64_t value;
    bool fits;
};
struct snk_int_u64 {
    uint64_t value;
    bool fits;
};
SNK_OUT snk_int_i64 snk_int_to_i64(snk_word w);
SNK_OUT snk_int_u64 snk_int_to_u64(snk_word w);
SNK_OUT uint64_t snk_int_low_bits(snk_word w);
SNK_OUT int snk_int_sign(snk_word w);
SNK_OUT int64_t snk_int_bit_length(snk_word w);
SNK_OUT int64_t snk_int_bit_count(snk_word w);   // the ones of |w|

// -- arithmetic ------------------------------------------------------------------------------

SNK_OUT snk_word snk_int_add(snk_word a, snk_word b);
SNK_OUT snk_word snk_int_sub(snk_word a, snk_word b);
SNK_OUT snk_word snk_int_mul(snk_word a, snk_word b);
// The same, built in a's cell where it is of the current heap and has the room.
SNK_OUT snk_word snk_int_add_into(snk_word a, snk_word b);
SNK_OUT snk_word snk_int_sub_into(snk_word a, snk_word b);
SNK_OUT snk_word snk_int_mul_into(snk_word a, snk_word b);
SNK_OUT snk_word snk_int_or_into(snk_word a, snk_word b);
SNK_OUT snk_word snk_int_copy(snk_word a);
SNK_OUT snk_word snk_int_neg(snk_word a);
SNK_OUT snk_word snk_int_abs(snk_word a);
SNK_OUT snk_word snk_int_invert(snk_word a);
SNK_OUT snk_word snk_int_and(snk_word a, snk_word b);
SNK_OUT snk_word snk_int_or(snk_word a, snk_word b);
SNK_OUT snk_word snk_int_xor(snk_word a, snk_word b);
SNK_OUT snk_word snk_int_gcd(snk_word a, snk_word b);
// a // b and a % b, or one of them (the other is then not made, and 0): SNK_ERR_ZERO_DIVISION.
struct snk_int_division {
    snk_word quo;
    snk_word rem;
    snk_status status;
};
SNK_OUT snk_int_division snk_int_divmod(snk_word a, snk_word b);
SNK_OUT snk_int_result snk_int_floordiv(snk_word a, snk_word b);
SNK_OUT snk_int_result snk_int_mod(snk_word a, snk_word b);
// SNK_ERR_NEGATIVE_SHIFT, SNK_ERR_SHIFT_TOO_LARGE.
SNK_OUT snk_int_result snk_int_lshift(snk_word a, snk_word n);
// SNK_ERR_NEGATIVE_SHIFT.
SNK_OUT snk_int_result snk_int_rshift(snk_word a, snk_word n);
SNK_OUT snk_word snk_int_pow(snk_word a, snk_word n);   // n >= 0
// SNK_ERR_ZERO_MODULUS, SNK_ERR_NOT_INVERTIBLE.
SNK_OUT snk_int_result snk_int_pow_mod(snk_word a, snk_word n, snk_word m);

// -- comparison, hash, float -----------------------------------------------------------------

SNK_OUT int snk_int_compare(snk_word a, snk_word b);            // -1, 0 or 1
SNK_OUT int snk_int_compare_double(snk_word a, double x);       // -1, 0 or 1, and 2 when x is a nan
SNK_OUT int64_t snk_int_hash(snk_word a);
// SNK_ERR_FLOAT_OVERFLOW.
SNK_OUT snk_int_float snk_int_to_double(snk_word a);
// SNK_ERR_ZERO_DIVISION, SNK_ERR_FLOAT_OVERFLOW.
SNK_OUT snk_int_float snk_int_truediv(snk_word a, snk_word b);

// -- text ------------------------------------------------------------------------------------
//
// The caller's buffer holds the text, of a size asked first.

// str(a) in two steps: ..._begin does the conversion and says how long the text is
// (SNK_ERR_TOO_MANY_DIGITS: nothing to finish), then ..._finish writes the `length` characters
// (no NUL) and gives back what the first step holds.
struct snk_int_decimal {
    size_t length;
    uint32_t* parts;   // base 10**9, least significant first: `small`, or memory of its own
    size_t count;
    bool negative;
    uint32_t small[24];
};
SNK_OUT snk_status snk_int_decimal_begin(snk_int_decimal* d, snk_word a);
SNK_OUT void snk_int_decimal_finish(snk_int_decimal* d, char* out);

// a in base 16, 8 or 2, "0x", "0o" or "0b" before the digits with `prefix`: the length of the
// text, and the text itself.
SNK_OUT size_t snk_int_base_length(snk_word a, int base, bool prefix);
SNK_OUT void snk_int_base_write(snk_word a, int base, bool prefix, char* out);

}  // extern "C"
