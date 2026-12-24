// SPDX-License-Identifier: MIT AND PSF-2.0
// The runtime's core: UTF-8 text, what str's methods read it by (runtime/src/core_text.cpp). A text
// is a pointer and a size in bytes, never ended by a NUL, and well-formed UTF-8, but that it may
// hold a lone surrogate (from chr()) in the three-byte form; snk_utf8_scan alone takes any bytes.
// Lengths and indexes are in code points where they say so. Nothing here allocates.
//
// snk_adjust_range is adapted from the ADJUST_INDICES macro of CPython 3.14's
// Objects/unicodeobject.c. Copyright (c) 2001 Python Software Foundation; All Rights Reserved.
// Copyright (c) Corporation for National Research Initiatives. Used under the PSF License
// Agreement, with the rest of CPython's LICENSE (snakehead/runtime/LICENSE-CPYTHON). Changes: a
// function over 64-bit positions, each given or not.
#pragma once

#include "base.hpp"
#include "bytes.hpp"
#include "unicode.hpp"
#include "../low.hpp"

extern "C" {

// -- code points -----------------------------------------------------------------------------

inline bool snk_utf8_is_continuation(char b) { return (static_cast<uint8_t>(b) & 0xC0) == 0x80; }

// The code point starting at byte `at` (below n), and the byte after it.
struct snk_utf8_point {
    uint32_t code;
    size_t next;
};
inline snk_utf8_point snk_utf8_decode(const char* t, size_t n, size_t at)
{
    snk_utf8_point p;
    p.code = snakehead::low::load<uint8_t>(t, at);
    p.next = at + 1;
    if (p.code < 0x80)
        return p;
    int extra = p.code >= 0xF0 ? 3 : p.code >= 0xE0 ? 2 : 1;
    p.code &= 0x3Fu >> extra;
    for (; extra > 0 && p.next < n; --extra) {
        p.code = (p.code << 6) | (snakehead::low::load<uint8_t>(t, p.next) & 0x3Fu);
        p.next += 1;
    }
    return p;
}

// The start of the code point that ends at byte `end` (above 0).
inline size_t snk_utf8_back(const char* t, size_t end)
{
    size_t at = end - 1;
    while (at > 0 && snk_utf8_is_continuation(snakehead::low::load<char>(t, at)))
        --at;
    return at;
}

// The bytes of c (at most snk_utf8_max) into out at `at`: the place after them.
inline constexpr size_t snk_utf8_max = 4;
inline size_t snk_utf8_encode(uint32_t c, char* out, size_t at)
{
    if (c < 0x80) {
        snakehead::low::store<uint8_t>(out, at, static_cast<uint8_t>(c));
        return at + 1;
    }
    if (c < 0x800) {
        snakehead::low::store<uint8_t>(out, at, static_cast<uint8_t>(0xC0 | (c >> 6)));
        snakehead::low::store<uint8_t>(out, at + 1, static_cast<uint8_t>(0x80 | (c & 0x3F)));
        return at + 2;
    }
    if (c < 0x10000) {
        snakehead::low::store<uint8_t>(out, at, static_cast<uint8_t>(0xE0 | (c >> 12)));
        snakehead::low::store<uint8_t>(out, at + 1, static_cast<uint8_t>(0x80 | ((c >> 6) & 0x3F)));
        snakehead::low::store<uint8_t>(out, at + 2, static_cast<uint8_t>(0x80 | (c & 0x3F)));
        return at + 3;
    }
    snakehead::low::store<uint8_t>(out, at, static_cast<uint8_t>(0xF0 | (c >> 18)));
    snakehead::low::store<uint8_t>(out, at + 1, static_cast<uint8_t>(0x80 | ((c >> 12) & 0x3F)));
    snakehead::low::store<uint8_t>(out, at + 2, static_cast<uint8_t>(0x80 | ((c >> 6) & 0x3F)));
    snakehead::low::store<uint8_t>(out, at + 3, static_cast<uint8_t>(0x80 | (c & 0x3F)));
    return at + 4;
}

// The code points of a text: its bytes less the continuations, counted eight at a time.
inline int64_t snk_utf8_length(const char* t, size_t n)
{
    size_t length = n;
    size_t i = 0;
    for (; i + 8 <= n; i += 8) {
        const uint64_t w = snakehead::low::load_at<uint64_t>(t, i);
        length -= static_cast<size_t>(snakehead::low::count_ones((w >> 7) & (~w >> 6) & 0x0101010101010101u));
    }
    for (; i < n; ++i)
        length -= snk_utf8_is_continuation(snakehead::low::load<char>(t, i)) ? 1 : 0;
    return static_cast<int64_t>(length);
}

// The byte `count` code points after byte `at`, where one starts (n when there are no more), and
// the byte `count` code points before the end (the text has as many).
size_t snk_utf8_forward(const char* t, size_t n, size_t at, int64_t count);
size_t snk_utf8_backward(const char* t, size_t n, int64_t count);

// The first ill-formed sequence of any bytes at or after `from`, as CPython's decoder reports it:
// from byte `start` to byte `end`, with the `count` code points between `from` and `start`.
// SNK_UTF8_OK: there is none, and both are n. (A surrogate is ill-formed here.)
enum snk_utf8_fault : int32_t {
    SNK_UTF8_OK = 0,
    SNK_UTF8_INVALID_START,          // a byte no sequence starts with
    SNK_UTF8_INVALID_CONTINUATION,   // a sequence cut short by a byte that cannot follow
    SNK_UTF8_UNEXPECTED_END          // a sequence cut short by the end
};
struct snk_utf8_check {
    size_t start;
    size_t end;
    int64_t count;
    snk_utf8_fault fault;
};
snk_utf8_check snk_utf8_scan(const char* s, size_t n, size_t from);

// The n bytes at s, code points of Latin-1, as UTF-8 into out (2 * n bytes hold any): its size.
size_t snk_utf8_from_latin1(char* out, const char* s, size_t n);

// Whether a text holds a surrogate.
bool snk_utf8_has_surrogate(const char* t, size_t n);

// str.isspace() for one code point: Python's whitespace.
inline bool snk_is_space(uint32_t c)
{
    return (c >= 0x09 && c <= 0x0D) || (c >= 0x1C && c <= 0x20) || c == 0x85 || c == 0xA0 || c == 0x1680
        || (c >= 0x2000 && c <= 0x200A) || c == 0x2028 || c == 0x2029 || c == 0x202F || c == 0x205F || c == 0x3000;
}

// The whitespace int() and float() take around a number: the same but for U+001C to U+001F, which
// CPython's conversion leaves in the text (Py_ISSPACE is asked of what is ASCII).
inline bool snk_is_number_space(uint32_t c) { return snk_is_space(c) && !(c >= 0x1C && c <= 0x1F); }

// Where str.splitlines() ends a line.
inline bool snk_is_line_break(uint32_t c)
{
    return c == '\n' || c == '\r' || c == 0x0B || c == 0x0C || c == 0x1C || c == 0x1D || c == 0x1E || c == 0x85
        || c == 0x2028 || c == 0x2029;
}

// -- positions -------------------------------------------------------------------------------

// The bounds of s[start:end], a sequence of n: an omitted one is the sequence's own, a negative one
// counts from the end. `begin` may be past n.
struct snk_bounds {
    int64_t begin;
    int64_t end;
};
inline snk_bounds snk_adjust_range(bool has_start, int64_t start, bool has_end, int64_t end, int64_t n)
{
    snk_bounds b;
    b.begin = has_start ? start : 0;
    b.end = has_end ? end : n;
    if (b.end > n) {
        b.end = n;
    } else if (b.end < 0) {
        b.end += n;
        if (b.end < 0)
            b.end = 0;
    }
    if (b.begin < 0) {
        b.begin += n;
        if (b.begin < 0)
            b.begin = 0;
    }
    return b;
}

// -- str's questions of a text ---------------------------------------------------------------

// Not empty, and each code point with one of `properties` (SNK_UNICODE_... of unicode.hpp).
bool snk_text_all_have(const char* t, size_t n, uint16_t properties);
// A code point with a property of `cased`, and none with one of `other`.
bool snk_text_cased_as(const char* t, size_t n, uint16_t cased, uint16_t other);
bool snk_text_is_title(const char* t, size_t n);
bool snk_text_is_identifier(const char* t, size_t n);
bool snk_text_is_space(const char* t, size_t n);

// -- text made from text ---------------------------------------------------------------------
//
// A result whose size is not known before it is made comes in pieces: each call goes on from byte
// `at`, writes whole code points while `room` bytes hold another (at least snk_piece_min of them),
// and returns how many bytes it wrote and where the next piece starts.
inline constexpr size_t snk_piece_min = 16;

// str's case methods, with the full mappings (one code point may give three). `cased` is whether
// the code point before `at` is cased: false at the start, then what the last piece returned.
enum snk_case : int32_t { SNK_CASE_UPPER, SNK_CASE_LOWER, SNK_CASE_FOLD, SNK_CASE_TITLE, SNK_CASE_CAPITALIZE, SNK_CASE_SWAP };
struct snk_case_piece {
    size_t size;
    size_t at;
    bool cased;
};
snk_case_piece snk_text_map_case(char* out, size_t room, const char* t, size_t n, snk_case how, size_t at, bool cased);

// repr(str) between its quotes, which are `quote`: what str.isprintable() refuses is escaped.
snk_piece snk_text_repr(char* out, size_t room, const char* t, size_t n, char quote, size_t at);

// strip(): what is left of t, whitespace taken off.
snk_range snk_text_strip(const char* t, size_t n, bool left, bool right);

// What is left of the text of a number, snk_is_number_space taken off both ends.
snk_range snk_text_strip_number(const char* t, size_t n);

// A text less a word, the code points up to whitespace: the first one, or with `last` the last.
snk_range snk_text_strip_word(const char* t, size_t n, bool last);

// What is left of t less the code points of the text `set` at its ends.
snk_range snk_text_strip_set(const char* t, size_t n, const char* set, size_t nset, bool left, bool right);

// split(): the next word at or after byte `at`; begin is n where there is none.
snk_range snk_text_word(const char* t, size_t n, size_t at);

// splitlines(): the line that starts at byte `at`: where its text ends, and where the next one starts, past
// the line's break. At the text's end without a break both are n.
struct snk_line {
    size_t end;
    size_t next;
};
snk_line snk_text_line(const char* t, size_t n, size_t at);

// -- text of a size worked out first ---------------------------------------------------------

// An ASCII text in another case, into n bytes.
void snk_text_map_ascii(char* out, const char* t, size_t n, snk_case how);

// s[a:b:step] of a text, `count` (one or more) code points of it from the one at byte `at` on: their bytes, into
// `out` where it is not null.
size_t snk_text_step(char* out, const char* t, size_t n, size_t at, int64_t step, int64_t count);

// expandtabs(): its size and its length, and the text into `out` where that is not null.
struct snk_expanded {
    uint64_t size;
    int64_t length;
};
snk_expanded snk_text_expand_tabs(char* out, const char* t, size_t n, int32_t tab);

// t with r before each of its first `count` code points, and at its end where there are fewer:
// what replace("", r) makes; n + count * nr bytes, of a count that is at most the length and one.
void snk_text_interleave(char* out, const char* t, size_t n, const char* r, size_t nr, int64_t count);

// -- numbers ---------------------------------------------------------------------------------

// t with each Unicode decimal digit as its ASCII digit, as int() and float() read it, into out (n
// bytes hold any result): its size.
size_t snk_text_ascii_digits(char* out, const char* t, size_t n);

// int(t) and int(t, base) of a text of ASCII digits: SNK_ERR_SYNTAX, SNK_ERR_RANGE (well-formed,
// past 64 bits), SNK_ERR_BASE; the value is 0 with an error.
struct snk_parsed {
    int64_t value;
    snk_status status;
};
snk_parsed snk_text_parse_int(const char* t, size_t n);
snk_parsed snk_text_parse_int_base(const char* t, size_t n, int base);

}  // extern "C"
