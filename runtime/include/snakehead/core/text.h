// SPDX-License-Identifier: MIT AND PSF-2.0
// The runtime's C core: UTF-8 text, what str's methods read it by (runtime/src/core/text.c). A text
// is a pointer and a size in bytes, never ended by a NUL, and well-formed UTF-8, but that it may
// hold a lone surrogate (from chr()) in the three-byte form; snk_utf8_scan alone takes any bytes.
// Lengths and indexes are in code points where they say so. Nothing here allocates.
//
// snk_adjust_range is adapted from the ADJUST_INDICES macro of CPython 3.14's
// Objects/unicodeobject.c. Copyright (c) 2001 Python Software Foundation; All Rights Reserved.
// Copyright (c) Corporation for National Research Initiatives. Used under the PSF License
// Agreement, with the rest of CPython's LICENSE (snakehead/runtime/LICENSE-CPYTHON). Changes: a
// function over 64-bit positions, each given or not.
#ifndef SNAKEHEAD_CORE_TEXT_H
#define SNAKEHEAD_CORE_TEXT_H

#include "base.h"

SNK_BEGIN_DECLS

// -- code points -----------------------------------------------------------------------------

SNK_INLINE bool snk_utf8_is_continuation(char b) { return ((unsigned char)b & 0xC0) == 0x80; }

// The code point starting at byte *at (below n), which moves past it.
SNK_INLINE uint32_t snk_utf8_decode(const char* t, size_t n, size_t* at)
{
    const unsigned char b = (unsigned char)t[(*at)++];
    if (b < 0x80)
        return b;
    int extra = b >= 0xF0 ? 3 : (b >= 0xE0 ? 2 : 1);
    uint32_t c = b & (0x3Fu >> extra);
    for (; extra > 0 && *at < n; --extra)
        c = (c << 6) | ((unsigned char)t[(*at)++] & 0x3Fu);
    return c;
}

// The start of the code point that ends at byte `end` (above 0).
SNK_INLINE size_t snk_utf8_back(const char* t, size_t end)
{
    size_t at = end - 1;
    while (at > 0 && snk_utf8_is_continuation(t[at]))
        --at;
    return at;
}

// The bytes of c (at most SNK_UTF8_MAX) into out: how many.
#define SNK_UTF8_MAX 4
SNK_INLINE size_t snk_utf8_encode(uint32_t c, char* out)
{
    if (c < 0x80) {
        out[0] = (char)c;
        return 1;
    }
    if (c < 0x800) {
        out[0] = (char)(0xC0 | (c >> 6));
        out[1] = (char)(0x80 | (c & 0x3F));
        return 2;
    }
    if (c < 0x10000) {
        out[0] = (char)(0xE0 | (c >> 12));
        out[1] = (char)(0x80 | ((c >> 6) & 0x3F));
        out[2] = (char)(0x80 | (c & 0x3F));
        return 3;
    }
    out[0] = (char)(0xF0 | (c >> 18));
    out[1] = (char)(0x80 | ((c >> 12) & 0x3F));
    out[2] = (char)(0x80 | ((c >> 6) & 0x3F));
    out[3] = (char)(0x80 | (c & 0x3F));
    return 4;
}

// The code points of a text.
SNK_INLINE int64_t snk_utf8_length(const char* t, size_t n)
{
    int64_t length = 0;
    for (size_t i = 0; i < n; ++i)
        length += snk_utf8_is_continuation(t[i]) ? 0 : 1;
    return length;
}

// The byte where code point i starts, 0 <= i <= length, the text's code points.
size_t snk_utf8_offset(const char* t, size_t n, int64_t length, int64_t i);

// The first ill-formed sequence of any bytes at or after *start, as CPython's decoder reports it:
// from byte *start to byte *end. SNK_UTF8_OK: there is none, and *start is n. (A surrogate is
// ill-formed here.)
typedef int snk_utf8_fault;
enum {
    SNK_UTF8_OK = 0,
    SNK_UTF8_INVALID_START,          // a byte no sequence starts with
    SNK_UTF8_INVALID_CONTINUATION,   // a sequence cut short by a byte that cannot follow
    SNK_UTF8_UNEXPECTED_END          // a sequence cut short by the end
};
snk_utf8_fault snk_utf8_scan(const char* s, size_t n, size_t* start, size_t* end);

// The n bytes at s, code points of Latin-1, as UTF-8 into out (2 * n bytes hold any): its size.
size_t snk_utf8_from_latin1(char* out, const char* s, size_t n);

// Whether a text holds a surrogate.
bool snk_utf8_has_surrogate(const char* t, size_t n);

// str.isspace() for one code point: Python's whitespace.
SNK_INLINE bool snk_is_space(uint32_t c)
{
    return (c >= 0x09 && c <= 0x0D) || (c >= 0x1C && c <= 0x20) || c == 0x85 || c == 0xA0 || c == 0x1680
        || (c >= 0x2000 && c <= 0x200A) || c == 0x2028 || c == 0x2029 || c == 0x202F || c == 0x205F || c == 0x3000;
}

// Where str.splitlines() ends a line.
SNK_INLINE bool snk_is_line_break(uint32_t c)
{
    return c == '\n' || c == '\r' || c == 0x0B || c == 0x0C || c == 0x1C || c == 0x1D || c == 0x1E || c == 0x85
        || c == 0x2028 || c == 0x2029;
}

// -- positions -------------------------------------------------------------------------------

// The bounds of s[start:end], a sequence of n, into *a and *b: an omitted one is the sequence's
// own, a negative one counts from the end. *a may be past n.
SNK_INLINE void snk_adjust_range(bool has_start, int64_t start, bool has_end, int64_t end, int64_t n, int64_t* a, int64_t* b)
{
    int64_t from = has_start ? start : 0, to = has_end ? end : n;
    if (to > n)
        to = n;
    else if (to < 0) {
        to += n;
        if (to < 0)
            to = 0;
    }
    if (from < 0) {
        from += n;
        if (from < 0)
            from = 0;
    }
    *a = from;
    *b = to;
}

// -- str's questions of a text ---------------------------------------------------------------

// Not empty, and each code point with one of `properties` (SNK_UNICODE_... of unicode.h).
bool snk_text_all_have(const char* t, size_t n, uint16_t properties);
// A code point with a property of `cased`, and none with one of `other`.
bool snk_text_cased_as(const char* t, size_t n, uint16_t cased, uint16_t other);
bool snk_text_is_title(const char* t, size_t n);
bool snk_text_is_identifier(const char* t, size_t n);
bool snk_text_is_space(const char* t, size_t n);

// -- text made from text ---------------------------------------------------------------------
//
// A result whose size is not known before it is made comes in pieces: each call goes on from the
// cursor, which starts as {0}, writes whole code points while `room` bytes hold another (at least
// SNK_PIECE_MIN of them), and returns how many bytes it wrote; the text is done when the cursor's
// `at` is n.
#define SNK_PIECE_MIN 16
typedef struct snk_text_cursor {
    size_t at;     // the next byte of the text
    bool cased;    // the code point before it is cased
} snk_text_cursor;

// str's case methods, with the full mappings (one code point may give three).
typedef int snk_case;
enum { SNK_CASE_UPPER, SNK_CASE_LOWER, SNK_CASE_FOLD, SNK_CASE_TITLE, SNK_CASE_CAPITALIZE, SNK_CASE_SWAP };
size_t snk_text_map_case(char* out, size_t room, const char* t, size_t n, snk_case how, snk_text_cursor* cursor);

// repr(str) between its quotes, which are `quote`: what str.isprintable() refuses is escaped.
size_t snk_text_repr(char* out, size_t room, const char* t, size_t n, char quote, snk_text_cursor* cursor);

// strip(): what is left of t, from *begin to *end (0 and the size before), whitespace taken off.
void snk_text_strip(const char* t, size_t* begin, size_t* end, bool left, bool right);

// -- numbers ---------------------------------------------------------------------------------

// t with each Unicode decimal digit as its ASCII digit, as int() and float() read it, into out (n
// bytes hold any result): its size.
size_t snk_text_ascii_digits(char* out, const char* t, size_t n);

// int(t) and int(t, base) of a text of ASCII digits: SNK_ERR_SYNTAX, SNK_ERR_RANGE (well-formed,
// past 64 bits), SNK_ERR_BASE. *out is written with SNK_OK only.
snk_status snk_text_parse_int(const char* t, size_t n, int64_t* out);
snk_status snk_text_parse_int_base(const char* t, size_t n, int base, int64_t* out);

SNK_END_DECLS

#endif
