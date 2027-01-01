// SPDX-License-Identifier: MIT AND PSF-2.0
// The runtime's core, text: UTF-8 and str's questions of a text (snakehead/core/text.hpp).
//
// final_sigma and snk_text_map_case's lowering are adapted from handle_capital_sigma and lower_ucs4
// of CPython 3.14's Objects/unicodeobject.c, over UTF-8 bytes instead of code point indexes, and the
// full case mappings' packing (`length << 24 | offset` into snk_unicode_special, the EXT flags) from
// Objects/unicodectype.c (EXTENDED_CASE_MASK and the >> 24 length): our own records (core_unicode.cpp).
// Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Copyright (c)
// Corporation for National Research Initiatives. Used under the PSF License Agreement, with the
// rest of CPython's LICENSE (snakehead/runtime/LICENSE-CPYTHON).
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
#include "snakehead/core/text.hpp"

#include "snakehead/core/bytes.hpp"
#include "snakehead/core/unicode.hpp"
#include "snakehead/low.hpp"

namespace snakehead::core::text {

SNK_FORCE_INLINE char get(const char* t, size_t i) { return low::load<char>(t, i); }
SNK_FORCE_INLINE uint8_t byte_at(const char* t, size_t i) { return low::load<uint8_t>(t, i); }
SNK_FORCE_INLINE void put(char* t, size_t i, char c) { low::store<char>(t, i, c); }

constexpr uint16_t cased_flags = SNK_UNICODE_LOWER | SNK_UNICODE_UPPER | SNK_UNICODE_TITLE;

// The nearest code point before the sigma that is not case-ignorable is cased, and the nearest after
// it that is not case-ignorable is not cased, or there is none.
static bool final_sigma(const char* t, size_t n, size_t start, size_t next)
{
    bool before = false;
    size_t at = start;
    while (at > 0) {
        at = snk_utf8_back(t, at);
        const snk_utf8_point p = snk_utf8_decode(t, n, at);
        const uint16_t flags = snk_unicode_flags(p.code);
        if ((flags & SNK_UNICODE_CASE_IGNORABLE) == 0) {
            before = (flags & cased_flags) != 0;
            break;
        }
    }
    if (!before)
        return false;
    at = next;
    while (at < n) {
        const snk_utf8_point p = snk_utf8_decode(t, n, at);
        const uint16_t flags = snk_unicode_flags(p.code);
        if ((flags & SNK_UNICODE_CASE_IGNORABLE) == 0)
            return (flags & cased_flags) == 0;
        at = p.next;
    }
    return true;
}

// What repr() and int() ask of a code point past ASCII. A microcontroller's build has small tables for the two
// (core_unicode.cpp), so that a program that calls no other method leaves the records out, 33 KB.
static bool is_printable(uint32_t c)
{
#if defined(SNAKEHEAD_MCU)
    return snk_unicode_is_printable(c);
#else
    return (snk_unicode_flags(c) & SNK_UNICODE_PRINTABLE) != 0;
#endif
}
// A decimal digit's value, -1 of another code point. The digits come in runs of ten from 0 (a Unicode stability
// policy), so it is the place in the run.
static int decimal_value(uint32_t c)
{
#if defined(SNAKEHEAD_MCU)
    return snk_unicode_decimal_value(c);
#else
    if ((snk_unicode_flags(c) & SNK_UNICODE_DECIMAL) == 0)
        return -1;
    uint32_t first = c;
    while ((snk_unicode_flags(first - 1) & SNK_UNICODE_DECIMAL) != 0)
        --first;
    return static_cast<int>((c - first) % 10);
#endif
}

// A full case mapping of c into out at `at`: a delta, or a run of snk_unicode_special. The place
// after it.
SNK_FORCE_INLINE size_t mapped(char* out, size_t at, uint32_t c, int32_t mapping, bool extended)
{
    const uint32_t m = static_cast<uint32_t>(mapping);
    if (!extended)
        return snk_utf8_encode(c + m, out, at);
    size_t next = at;
    for (uint32_t k = 0; k < (m >> 24); ++k)
        next = snk_utf8_encode(snk_unicode_special[(m & 0xFFFFFF) + k], out, next);
    return next;
}

// What title, capitalize and swapcase make of one code point (SNK_CASE_SWAP: keep it)
SNK_FORCE_INLINE snk_case case_of(snk_case how, bool first, bool cased, uint16_t flags)
{
    if (how == SNK_CASE_TITLE)
        return cased ? SNK_CASE_LOWER : SNK_CASE_TITLE;
    if (how == SNK_CASE_CAPITALIZE)
        return first ? SNK_CASE_TITLE : SNK_CASE_LOWER;
    if (how == SNK_CASE_SWAP)
        return (flags & SNK_UNICODE_UPPER) != 0 ? SNK_CASE_LOWER : (flags & SNK_UNICODE_LOWER) != 0 ? SNK_CASE_UPPER : SNK_CASE_SWAP;
    return how;
}

// number: the whitespace is a number's
SNK_FORCE_INLINE snk_range strip(const char* t, size_t n, bool left, bool right, bool number)
{
    snk_range r;
    r.begin = 0;
    r.end = n;
    while (left && r.begin < r.end) {
        const snk_utf8_point p = snk_utf8_decode(t, r.end, r.begin);
        if (!(number ? snk_is_number_space(p.code) : snk_is_space(p.code)))
            break;
        r.begin = p.next;
    }
    while (right && r.end > r.begin) {
        const size_t start = snk_utf8_back(t, r.end);
        const snk_utf8_point p = snk_utf8_decode(t, r.end, start);
        if (!(number ? snk_is_number_space(p.code) : snk_is_space(p.code)))
            break;
        r.end = start;
    }
    return r;
}

// How many of the 8 bytes from byte `at` start a code point
SNK_FORCE_INLINE int64_t starts_in(const char* t, size_t at)
{
    const uint64_t w = low::load_at<uint64_t>(t, at);
    return 8 - low::count_ones((w >> 7) & (~w >> 6) & 0x0101010101010101u);
}

static snk_parsed refused(snk_status status)
{
    snk_parsed p;
    p.value = 0;
    p.status = status;
    return p;
}

// The largest magnitude of 64 bits: 2**63 for a negative value
static uint64_t magnitude_limit(bool negative) { return static_cast<uint64_t>(INT64_MAX) + (negative ? 1 : 0); }

// A magnitude and a sign as the value. (With an overflow, reading went on to the text's end, as a
// bad character after it is an error of syntax.)
static snk_parsed signed_value(uint64_t magnitude, bool negative, bool overflow)
{
    if (overflow)
        return refused(SNK_ERR_RANGE);
    snk_parsed p;
    p.value = static_cast<int64_t>(negative ? 0 - magnitude : magnitude);
    p.status = SNK_OK;
    return p;
}

// The base a prefix's letter names, 0 for none
static int named_base(char letter)
{
    const char p = snk_ascii_to_lower(letter);
    return p == 'x' ? 16 : p == 'o' ? 8 : p == 'b' ? 2 : 0;
}

SNK_FORCE_INLINE bool digit_below(char c, int base)
{
    const int d = snk_ascii_digit_value(c);
    return d >= 0 && d < base;
}

extern "C" {

size_t snk_utf8_forward(const char* t, size_t n, size_t start, int64_t count)
{
    size_t at = start;
    int64_t left = count;
    while (n - at >= 8) {
        const int64_t starts = starts_in(t, at);
        if (starts > left)
            break;
        left -= starts;
        at += 8;
    }
    for (; at < n; ++at) {
        if (snk_utf8_is_continuation(get(t, at)))
            continue;
        if (left == 0)
            break;
        --left;
    }
    return at;
}

size_t snk_utf8_backward(const char* t, size_t n, int64_t count)
{
    size_t at = n;
    int64_t left = count;
    while (at >= 8) {
        const int64_t starts = starts_in(t, at - 8);
        if (starts >= left)
            break;
        left -= starts;
        at -= 8;
    }
    while (left > 0) {
        --at;
        left -= snk_utf8_is_continuation(get(t, at)) ? 0 : 1;
    }
    return at;
}

// Whether three bytes that follow the pattern 1110xxxx 10xxxxxx 10xxxxxx, the low ones of w, are a longer form than
// needed (E0, then 80 to 9F) or a surrogate (ED, then A0 to BF)
SNK_FORCE_INLINE bool refused_three(uint64_t w)
{
    const uint64_t key = w & 0x200F;
    return key == 0 || key == 0x200D;
}
// The same of 11110xxx and three more: F0, then 80 to 8F; F4, then 90 and up; F5 to F7
SNK_FORCE_INLINE bool refused_four(uint64_t w)
{
    const uint64_t lead = w & 0x07;
    return (w & 0x3007) == 0 || lead > 4 || (lead == 4 && (w & 0x3000) != 0);
}

// The 8 bytes at i, with zeros after the text's end: the text has 8 bytes or more
SNK_FORCE_INLINE uint64_t word_at(const char* s, size_t n, size_t i)
{
    return n - i >= 8 ? low::load_little(s, i) : low::load_little(s, n - 8) >> (8 * (8 - (n - i)));
}

// Goes on over valid sequences from byte r.start, where one starts, and counts them: a word at a time, by the patterns of
// their bits. It stops at n or before a fault. (A sequence that the end cuts short meets the zeros, and is a fault.)
static snk_utf8_check scan_words(const char* s, size_t n, snk_utf8_check from)
{
    size_t i = from.start;
    int64_t count = 0;
    while (i < n) {
        uint64_t w = word_at(s, n, i);
        const uint64_t high = w & 0x8080808080808080u;
        if (high == 0) {
            const size_t more = n - i < 8 ? n - i : 8;
            i += more;
            count += static_cast<int64_t>(more);
            while (n - i >= 16 && ((low::load_little(s, i) | low::load_little(s, i + 8)) & 0x8080808080808080u) == 0) {
                i += 16;
                count += 16;
            }
            continue;
        }
        if ((w & 0x80) == 0) {   // the ASCII before the first other byte: the bytes below the lowest high bit
            const uint64_t lowest = high >> 7;
            const uint64_t bytes = ((lowest - 1) & ~lowest & 0x0101010101010101u) * 0x0101010101010101u >> 56;
            i += static_cast<size_t>(bytes);
            count += static_cast<int64_t>(bytes);
            w = word_at(s, n, i);
        }
        if ((w & 0xC0E0) == 0x80C0) {   // of two bytes, or four of them; C0 and C1 are longer forms than needed
            if ((w & 0x1E) == 0)
                break;
            if ((w & 0xC0E0C0E0C0E0C0E0u) == 0x80C080C080C080C0u) {   // (a branch: the next place must not wait for the test)
                if ((w & 0x1E0000) == 0 || (w & 0x1E00000000u) == 0 || (w & 0x1E000000000000u) == 0)
                    break;
                i += 8;
                count += 4;
                continue;
            }
            i += 2;
            count += 1;
            continue;
        }
        if ((w & 0xC0C0F0) == 0x8080E0) {   // of three, or two of them
            if (refused_three(w))
                break;
            if ((w & 0xC0C0F0000000u) == 0x8080E0000000u) {
                if (refused_three(w >> 24))
                    break;
                i += 6;
                count += 2;
                while (n - i >= 8) {   // and more of them
                    w = low::load_little(s, i);
                    if ((w & 0xC0C0F0C0C0F0u) != 0x8080E08080E0u || refused_three(w) || refused_three(w >> 24))
                        break;
                    i += 6;
                    count += 2;
                }
                continue;
            }
            i += 3;
            count += 1;
            continue;
        }
        if ((w & 0xC0C0C0F8u) != 0x808080F0u || refused_four(w))
            break;
        i += 4;
        count += 1;
    }
    snk_utf8_check r = from;
    r.start = i;
    r.count = count;
    return r;
}

snk_utf8_check snk_utf8_scan(const char* s, size_t n, size_t from)
{
    snk_utf8_check r;
    r.start = from;
    r.end = n;
    r.count = 0;
    r.fault = SNK_UTF8_OK;
#if !defined(SNAKEHEAD_MCU)   // (a microcontroller has no words of 8 bytes to gain by, and little room)
    if (n >= 8 && from < n)
        r = scan_words(s, n, r);
#endif
    while (r.start < n) {
        const size_t i = r.start;
        const uint8_t c = byte_at(s, i);
        if (c >= 0x80 && (c < 0xC2 || c > 0xF4)) {
            r.end = i + 1;
            r.fault = SNK_UTF8_INVALID_START;
            return r;
        }
        const size_t need = c < 0x80 ? 0 : c < 0xE0 ? 1 : c < 0xF0 ? 2 : 3;
        // the second byte's range (E0, F0: no longer form than needed; ED: no surrogates; F4: no
        // code point past the last)
        const uint8_t least = c == 0xE0 ? 0xA0 : c == 0xF0 ? 0x90 : 0x80;
        const uint8_t most = c == 0xED ? 0x9F : c == 0xF4 ? 0x8F : 0xBF;
        for (size_t k = 1; k <= need; ++k) {
            if (n - i <= k) {
                r.fault = SNK_UTF8_UNEXPECTED_END;
                return r;
            }
            const uint8_t b = byte_at(s, i + k);
            if (b < (k == 1 ? least : 0x80) || b > (k == 1 ? most : 0xBF)) {
                r.end = i + k;
                r.fault = SNK_UTF8_INVALID_CONTINUATION;
                return r;
            }
        }
        r.start += need + 1;
        r.count += 1;
    }
    return r;
}

bool snk_utf8_has_surrogate(const char* t, size_t n)
{
    // the three-byte form ED A0..BF xx
    size_t i = 0;
    while (i < n) {
        const size_t next = low::find_byte(low::at(t, i), 0xED, n - i);
        if (next == low::none)
            return false;
        i += next + 1;
        if (i < n && byte_at(t, i) >= 0xA0)
            return true;
    }
    return false;
}

size_t snk_utf8_from_latin1(char* out, const char* s, size_t n)
{
    size_t size = 0;
    for (size_t i = 0; i < n; ++i)
        size = snk_utf8_encode(byte_at(s, i), out, size);
    return size;
}

// -- str's questions of a text -----------------------------------------------------------

bool snk_text_all_have(const char* t, size_t n, uint16_t properties)
{
    size_t at = 0;
    while (at < n) {
        const snk_utf8_point p = snk_utf8_decode(t, n, at);
        if ((snk_unicode_flags(p.code) & properties) == 0)
            return false;
        at = p.next;
    }
    return n != 0;
}

bool snk_text_cased_as(const char* t, size_t n, uint16_t cased, uint16_t other)
{
    bool any = false;
    size_t at = 0;
    while (at < n) {
        const snk_utf8_point p = snk_utf8_decode(t, n, at);
        const uint16_t flags = snk_unicode_flags(p.code);
        if ((flags & other) != 0)
            return false;
        any = any || (flags & cased) != 0;
        at = p.next;
    }
    return any;
}

// uppercase and titlecase code points only after uncased ones, lowercase only after cased ones
bool snk_text_is_title(const char* t, size_t n)
{
    bool any = false, previous = false;
    size_t at = 0;
    while (at < n) {
        const snk_utf8_point p = snk_utf8_decode(t, n, at);
        const uint16_t flags = snk_unicode_flags(p.code);
        const bool upper = (flags & (SNK_UNICODE_UPPER | SNK_UNICODE_TITLE)) != 0, lower = (flags & SNK_UNICODE_LOWER) != 0;
        if (upper ? previous : lower && !previous)
            return false;
        previous = upper || lower;
        any = any || previous;
        at = p.next;
    }
    return any;
}

// XID_Start (or '_') first, XID_Continue after; keywords count, as in CPython
bool snk_text_is_identifier(const char* t, size_t n)
{
    uint16_t wanted = SNK_UNICODE_XID_START;
    size_t at = 0;
    while (at < n) {
        const snk_utf8_point p = snk_utf8_decode(t, n, at);
        if ((snk_unicode_flags(p.code) & wanted) == 0)
            return false;
        wanted = SNK_UNICODE_XID_CONTINUE;
        at = p.next;
    }
    return n != 0;
}

bool snk_text_is_space(const char* t, size_t n)
{
    size_t at = 0;
    while (at < n) {
        const snk_utf8_point p = snk_utf8_decode(t, n, at);
        if (!snk_is_space(p.code))
            return false;
        at = p.next;
    }
    return n != 0;
}

// -- text made from text -----------------------------------------------------------------

snk_case_piece snk_text_map_case(char* out, size_t room, const char* t, size_t n, snk_case how, size_t start, bool start_cased)
{
    size_t size = 0, at = start;
    bool cased = start_cased;
    while (at < n && room - size >= snk_piece_min) {
        const snk_utf8_point p = snk_utf8_decode(t, n, at);
        const size_t i = snk_unicode_find(p.code);
        const uint16_t flags = snk_unicode_records[i].flags;
        const snk_case to = case_of(how, at == 0, cased, flags);
        if (to == SNK_CASE_UPPER)
            size = mapped(out, size, p.code, snk_unicode_records[i].upper, (flags & SNK_UNICODE_EXT_UPPER) != 0);
        else if (to == SNK_CASE_LOWER && p.code == 0x3A3)   // capital sigma: final or not
            size = snk_utf8_encode(final_sigma(t, n, at, p.next) ? 0x3C2 : 0x3C3, out, size);
        else if (to == SNK_CASE_LOWER)
            size = mapped(out, size, p.code, snk_unicode_records[i].lower, (flags & SNK_UNICODE_EXT_LOWER) != 0);
        else if (to == SNK_CASE_TITLE)
            size = mapped(out, size, p.code, snk_unicode_records[i].title, (flags & SNK_UNICODE_EXT_TITLE) != 0);
        else if (to == SNK_CASE_FOLD)
            size = mapped(out, size, p.code, snk_unicode_records[i].fold, (flags & SNK_UNICODE_EXT_FOLD) != 0);
        else
            size = snk_utf8_encode(p.code, out, size);
        cased = (flags & cased_flags) != 0;
        at = p.next;
    }
    snk_case_piece r;
    r.size = size;
    r.at = at;
    r.cased = cased;
    return r;
}

snk_piece snk_text_repr(char* out, size_t room, const char* t, size_t n, char quote, size_t start)
{
    size_t size = 0, at = start;
    while (at < n && room - size >= snk_piece_min) {
        const uint8_t b = byte_at(t, at);
        if (b >= 0x20 && b < 0x7F) {
            const char c = static_cast<char>(b);
            if (c == quote || c == '\\') {
                put(out, size, '\\');
                ++size;
            }
            put(out, size, c);
            ++size;
            ++at;
            continue;
        }
        const snk_utf8_point p = snk_utf8_decode(t, n, at);
        if (p.code >= 0x80 && is_printable(p.code))
            size = snk_utf8_encode(p.code, out, size);
        else
            size += snk_escape(low::at(out, size), p.code);
        at = p.next;
    }
    snk_piece r;
    r.size = size;
    r.at = at;
    return r;
}

snk_range snk_text_strip(const char* t, size_t n, bool left, bool right) { return strip(t, n, left, right, false); }
snk_range snk_text_strip_number(const char* t, size_t n) { return strip(t, n, true, true, true); }

snk_range snk_text_strip_word(const char* t, size_t n, bool last)
{
    snk_range r;
    r.begin = 0;
    r.end = n;
    while (!last && r.begin < n) {
        const snk_utf8_point p = snk_utf8_decode(t, n, r.begin);
        if (snk_is_space(p.code))
            break;
        r.begin = p.next;
    }
    while (last && r.end > 0) {
        const size_t start = snk_utf8_back(t, r.end);
        const snk_utf8_point p = snk_utf8_decode(t, r.end, start);
        if (snk_is_space(p.code))
            break;
        r.end = start;
    }
    return r;
}

// The length of the code point whose first byte is at `at`
SNK_FORCE_INLINE size_t point_size(const char* t, size_t n, size_t at)
{
    size_t end = at + 1;
    while (end < n && snk_utf8_is_continuation(low::load<char>(t, end)))
        end += 1;
    return end - at;
}

snk_range snk_text_strip_set(const char* t, size_t n, const char* set, size_t nset, bool left, bool right)
{
    // (a code point's bytes are found in a text only where it is)
    snk_range r;
    r.begin = 0;
    r.end = n;
    while (left && r.begin < r.end) {
        const size_t size = point_size(t, r.end, r.begin);
        if (snk_bytes_find(set, nset, low::at(t, r.begin), size, 0) == snk_not_found)
            break;
        r.begin += size;
    }
    while (right && r.end > r.begin) {
        const size_t start = snk_utf8_back(t, r.end);
        if (snk_bytes_find(set, nset, low::at(t, start), r.end - start, 0) == snk_not_found)
            break;
        r.end = start;
    }
    return r;
}

// Whether the code point at `at` is whitespace, and how many bytes it has
struct spaced {
    size_t size;
    bool space;
};
SNK_FORCE_INLINE spaced space_at(const char* t, size_t n, size_t at)
{
    spaced r;
    const char c = low::load<char>(t, at);
    if (static_cast<uint8_t>(c) < 0x80) {
        r.size = 1;
        r.space = snk_is_space(static_cast<uint8_t>(c));
        return r;
    }
    const snk_utf8_point p = snk_utf8_decode(t, n, at);
    r.size = p.next - at;
    r.space = snk_is_space(p.code);
    return r;
}

snk_range snk_text_word(const char* t, size_t n, size_t at)
{
    snk_range r;
    r.begin = at;
    while (r.begin < n) {
        const spaced s = space_at(t, n, r.begin);
        if (!s.space)
            break;
        r.begin += s.size;
    }
    r.end = r.begin;
    while (r.end < n) {
        const spaced s = space_at(t, n, r.end);
        if (s.space)
            break;
        r.end += s.size;
    }
    return r;
}

snk_line snk_text_line(const char* t, size_t n, size_t at)
{
    snk_line r;
    for (size_t i = at; i < n; ++i) {
        // eight bytes of ASCII with no control character among them
        while (n - i >= 8) {
            const uint64_t w = low::load_little(t, i);
            if (((w | (w - 0x2020202020202020u)) & 0x8080808080808080u) != 0)
                break;
            i += 8;
        }
        if (i == n)
            break;
        const uint8_t b = low::load<uint8_t>(t, i);
        // of the breaks past ASCII, U+0085 starts with C2, U+2028 and U+2029 with E2
        if (b >= 0x20 && b != 0xC2 && b != 0xE2)
            continue;
        const snk_utf8_point p = snk_utf8_decode(t, n, i);
        if (!snk_is_line_break(p.code))
            continue;
        r.end = i;
        r.next = p.next;
        if (b == '\r' && p.next < n && low::load<char>(t, p.next) == '\n')
            r.next += 1;   // \r\n is one break
        return r;
    }
    r.end = n;
    r.next = n;
    return r;
}

void snk_text_map_ascii(char* out, const char* t, size_t n, snk_case how)
{
    if (how == SNK_CASE_UPPER) {
        snk_bytes_upper(out, t, n);
        return;
    }
    if (how == SNK_CASE_LOWER || how == SNK_CASE_FOLD || (how == SNK_CASE_CAPITALIZE && n > 0)) {
        snk_bytes_lower(out, t, n);
        if (how == SNK_CASE_CAPITALIZE)
            low::store<char>(out, 0, snk_ascii_to_upper(low::load<char>(t, 0)));
        return;
    }
    if (how == SNK_CASE_SWAP) {
        for (size_t i = 0; i < n; ++i) {   // (a letter's two cases differ in one bit)
            const char c = low::load<char>(t, i);
            low::store<char>(out, i, static_cast<char>(c ^ (snk_ascii_is_letter(c) ? 0x20 : 0)));
        }
        return;
    }
    bool cased = false;
    for (size_t i = 0; i < n; ++i) {
        const char c = low::load<char>(t, i);
        low::store<char>(out, i, cased ? snk_ascii_to_lower(c) : snk_ascii_to_upper(c));
        cased = snk_ascii_is_letter(c);
    }
}

// The byte `step` code points after the one at `at`, or before it
SNK_FORCE_INLINE size_t stepped(const char* t, size_t n, size_t at, int64_t step)
{
    if (step > 8)
        return snk_utf8_forward(t, n, at, step);
    if (step < -8)
        return snk_utf8_backward(t, at, -step);
    size_t to = at;
    for (int64_t k = step; k > 0; --k)
        to += point_size(t, n, to);
    for (int64_t k = step; k < 0; ++k)
        to = snk_utf8_back(t, to);
    return to;
}

size_t snk_text_step(char* out, const char* t, size_t n, size_t at, int64_t step, int64_t count)
{
    if (out == nullptr && step == -1)   // all from the last one to the end of the first
        return at + point_size(t, n, at) - snk_utf8_backward(t, at, count - 1);
    size_t size = 0;
    size_t from = at;
    for (int64_t left = count; left > 0; --left) {
        const size_t bytes = point_size(t, n, from);
        for (size_t i = 0; out != nullptr && i < bytes; ++i)
            low::store<char>(out, size + i, low::load<char>(t, from + i));
        size += bytes;
        if (left > 1)
            from = stepped(t, n, from, step);
    }
    return size;
}

snk_expanded snk_text_expand_tabs(char* out, const char* t, size_t n, int32_t tab)
{
    snk_expanded r;
    r.size = 0;
    r.length = 0;
    int64_t column = 0;
    size_t from = 0;   // what is not written yet
    for (size_t i = 0; i < n; ++i) {
        const char c = low::load<char>(t, i);
        if (c != '\t') {
            const int64_t one = snk_utf8_is_continuation(c) ? 0 : 1;
            r.length += one;
            column = c == '\n' || c == '\r' ? 0 : column + one;
            continue;
        }
        const int64_t spaces = tab > 0 ? tab - column % tab : 0;
        if (out != nullptr) {
            snk_bytes_copy(low::at(out, static_cast<size_t>(r.size)), low::at(t, from), i - from);
            low::fill(low::at(out, static_cast<size_t>(r.size) + (i - from)), ' ', static_cast<size_t>(spaces));
        }
        r.size += i - from + static_cast<uint64_t>(spaces);
        r.length += spaces;
        column += spaces;
        from = i + 1;
    }
    if (out != nullptr)
        snk_bytes_copy(low::at(out, static_cast<size_t>(r.size)), low::at(t, from), n - from);
    r.size += n - from;
    return r;
}

void snk_text_interleave(char* out, const char* t, size_t n, const char* r, size_t nr, int64_t count)
{
    size_t to = 0, from = 0;
    for (int64_t left = count; left > 0; --left) {
        snk_bytes_copy(low::at(out, to), r, nr);
        to += nr;
        if (from < n) {
            const size_t size = point_size(t, n, from);
            snk_bytes_copy(low::at(out, to), low::at(t, from), size);
            to += size;
            from += size;
        }
    }
    snk_bytes_copy(low::at(out, to), low::at(t, from), n - from);
}

// -- numbers -----------------------------------------------------------------------------

// CPython's _PyUnicode_TransformDecimalAndSpaceToASCII, the digits
size_t snk_text_ascii_digits(char* out, const char* t, size_t n)
{
    size_t size = 0, at = 0;
    while (at < n) {
        const snk_utf8_point p = snk_utf8_decode(t, n, at);
        const int digit = p.code >= 0x80 ? decimal_value(p.code) : -1;
        if (digit >= 0) {
            put(out, size, static_cast<char>('0' + digit));
            ++size;
        } else {
            low::copy(low::at(out, size), low::at(t, at), p.next - at);
            size += p.next - at;
        }
        at = p.next;
    }
    return size;
}

snk_parsed snk_text_parse_int(const char* t, size_t n)
{
    const snk_range r = strip(t, n, true, true, true);
    size_t at = r.begin;
    bool negative = false;
    if (at < r.end && (get(t, at) == '+' || get(t, at) == '-')) {
        negative = get(t, at) == '-';
        ++at;
    }
    if (at == r.end)
        return refused(SNK_ERR_SYNTAX);
    const uint64_t limit = magnitude_limit(negative);
    uint64_t magnitude = 0;
    bool overflow = false;
    for (size_t i = at; i < r.end; ++i) {
        const char c = get(t, i);
        if (c == '_') {   // only between two digits, as in a literal
            if (i == at || i + 1 == r.end || !snk_ascii_is_digit(get(t, i + 1)) || !snk_ascii_is_digit(get(t, i - 1)))
                return refused(SNK_ERR_SYNTAX);
            continue;
        }
        if (!snk_ascii_is_digit(c))
            return refused(SNK_ERR_SYNTAX);
        const uint64_t digit = static_cast<uint64_t>(c - '0');
        if (magnitude > (limit - digit) / 10)
            overflow = true;
        else
            magnitude = magnitude * 10 + digit;
    }
    return signed_value(magnitude, negative, overflow);
}

snk_parsed snk_text_parse_int_base(const char* t, size_t n, int base)
{
    if (base != 0 && (base < 2 || base > 36))
        return refused(SNK_ERR_BASE);
    const snk_range r = strip(t, n, true, true, true);
    size_t at = r.begin;
    bool negative = false;
    if (at < r.end && (get(t, at) == '+' || get(t, at) == '-')) {
        negative = get(t, at) == '-';
        ++at;
    }
    // base 0: a prefix names the base; without one, an initial 0 allows only zeros (CPython's
    // "leading zeros in decimal integer literals are not permitted"). A base in 2..36 takes only
    // the prefix that names it, as CPython does (so int("0b1", 16) is 177).
    int effective = base == 0 ? 10 : base;
    bool only_zeros = false;
    bool after_prefix = false;
    if (at + 1 < r.end && get(t, at) == '0') {
        const int named = named_base(get(t, at + 1));
        after_prefix = named != 0 && (base == 0 || base == named);
        only_zeros = base == 0 && !after_prefix;
        if (after_prefix) {
            effective = named;
            at += 2;
        }
    }
    const uint64_t limit = magnitude_limit(negative), radix = static_cast<uint64_t>(effective);
    uint64_t magnitude = 0;
    bool overflow = false;
    bool any_nonzero = false;
    bool seen_digit = false;
    bool last_was_digit = after_prefix;   // an underscore may follow the prefix
    for (size_t i = at; i < r.end; ++i) {
        const char c = get(t, i);
        if (c == '_') {   // only between two digits, or after a prefix, as in a literal
            if (!last_was_digit || i + 1 == r.end || !digit_below(get(t, i + 1), effective))
                return refused(SNK_ERR_SYNTAX);
            last_was_digit = false;
            continue;
        }
        const int d = snk_ascii_digit_value(c);
        if (d < 0 || d >= effective)
            return refused(SNK_ERR_SYNTAX);
        const uint64_t digit = static_cast<uint64_t>(d);
        seen_digit = true;
        any_nonzero = any_nonzero || d != 0;
        if (magnitude > (limit - digit) / radix)
            overflow = true;
        else
            magnitude = magnitude * radix + digit;
        last_was_digit = true;
    }
    if (!seen_digit || (only_zeros && any_nonzero))
        return refused(SNK_ERR_SYNTAX);
    return signed_value(magnitude, negative, overflow);
}

}  // extern "C"

}  // namespace snakehead::core::text
