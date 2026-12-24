// SPDX-License-Identifier: MIT
// The runtime's core, the texts of numbers: a float's digits, repr(), format()'s number part, float() of a text,
// round() (docs/design/c-core.md).
//
// Every result is the one correctly rounded value, whatever the machine's rounding mode, and nothing
// here computes with a double: its bits are read, and made. No 128-bit type is needed.
//
// The notices of what is adapted from CPython are in runtime/src/core_number.cpp.
#pragma once

#include "snakehead/core/base.hpp"
#include "snakehead/core/bytes.hpp"
#include "snakehead/core/text.hpp"

extern "C" {

// -- integers --------------------------------------------------------------------------------

// v's decimal digits into out (snk_int_text_max bytes hold any): how many bytes.
inline constexpr size_t snk_int_text_max = 20;
size_t snk_u64_text(char* out, uint64_t v);
size_t snk_i64_text(char* out, int64_t v);

// -- a float's text --------------------------------------------------------------------------

// repr(v) into out (snk_float_repr_max bytes hold any): the shortest digits that read back as v, the nearest
// to v where there are several, laid out as CPython does.
inline constexpr size_t snk_float_repr_max = 32;
size_t snk_float_repr(char* out, double v);

// How format() writes a float that is not negative: its type, 'e', 'f' or 'g', or 0 for a spec with no
// type, which writes repr()'s digits (a precision below 0) or, like 'g', that many. `alt` is '#'.
struct snk_float_form {
    char type;
    bool alt;
    int32_t precision;
};
// The bytes that hold v's text in a form, and the text into them: how many it took. v is finite and its
// sign is left out.
size_t snk_float_text_room(double v, snk_float_form form);
size_t snk_float_text(char* out, double v, snk_float_form form);

// -- a text's float --------------------------------------------------------------------------

// float(t) of a text of ASCII digits, the nearest double (to even between two): SNK_ERR_SYNTAX and 0
// where t is no float.
struct snk_parsed_float {
    double value;
    snk_status status;
};
snk_parsed_float snk_text_parse_float(const char* t, size_t n);

// round(v, places) of a finite v: the nearest double to v's own value rounded to so many decimal places,
// to even between two (an infinity past a double's range).
double snk_float_round(double v, int64_t places);

// -- the layout of a number in a field ----------------------------------------------------------

// A format spec ([[fill]align][sign][z][#][0][width][grouping][.precision[grouping]][type]), which the caller has
// checked but for SNK_ERR_RANGE: a width or a precision past 64 bits. `aligned` is the type's own
// alignment, '>' of a number, '<' of a str: which of the two decides what a 0 before the width does.
struct snk_spec {
    int64_t width;       // -1 for none, as the precision
    int64_t precision;
    uint32_t fill_size;  // the fill is the spec's first so many bytes; 0 for `fill`
    char fill;           // ' ' or '0'
    char align;          // 0 for none
    char sign;
    char group;          // 0, ',' or '_'
    char fraction_group; // the same, between the digits after the point (3.14)
    char type;           // 0 for none
    bool no_neg_0;       // z
    bool alt;            // #
    snk_status status;
};
snk_spec snk_spec_read(const char* t, size_t n, char aligned);

// The fills around a text of n code points, of which a sign and a prefix come first: before it, between
// the sign and the rest, and after it.
struct snk_padding {
    int64_t before;
    int64_t inside;
    int64_t after;
};
inline snk_padding snk_pad(int64_t width, char align, int64_t n)
{
    snk_padding p;
    p.before = 0;
    p.inside = 0;
    p.after = 0;
    const int64_t fills = width > n ? width - n : 0;
    if (align == '<') {
        p.after = fills;
    } else if (align == '^') {
        p.before = fills / 2;
        p.after = fills - fills / 2;
    } else if (align == '=') {
        p.inside = fills;
    } else {
        p.before = fills;
    }
    return p;
}

// n digits with a separator between each `every` from the right, and zeros in front, grouped too, until
// the text is at least `width` long (0 for none; it never starts with a separator, and so may be
// one longer): how many digits with the zeros, how many bytes for those, and the text into them.
inline int64_t snk_group_digits(int64_t n, int64_t every, int64_t width)
{
    const int64_t needed = width <= 0 ? 1 : width - width / (every + 1) + (width % (every + 1) == 0 ? 1 : 0);
    return n > needed ? n : needed;
}
inline int64_t snk_group_size(int64_t digits, int64_t every) { return digits + (digits - 1) / every; }
void snk_group(char* out, const char* t, int64_t n, char separator, int64_t every, int64_t digits);
// The n bytes at t, a number's text from its point on, with a separator between each three digits from the
// point: how many bytes, at most n + n / 3.
size_t snk_group_fraction(char* out, const char* t, size_t n, char separator);

// -- the tables (tools/number_tables.py) ---------------------------------------------------------

extern const uint64_t snk_ten_kept[52];
extern const uint64_t snk_ten_five[27];
extern const uint32_t snk_ten_short[42];

}  // extern "C"
