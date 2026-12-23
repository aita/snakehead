// SPDX-License-Identifier: MIT AND PSF-2.0
// The runtime's C core, text: UTF-8 and str's questions of a text (snakehead/core/text.h).
//
// final_sigma and snk_text_map_case's lowering are adapted from handle_capital_sigma and lower_ucs4
// of CPython 3.14's Objects/unicodeobject.c, over UTF-8 bytes instead of code point indexes, and the
// full case mappings' packing (`length << 24 | offset` into snk_unicode_special, the EXT flags) from
// Objects/unicodectype.c (EXTENDED_CASE_MASK and the >> 24 length): our own records (unicode.c).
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
#include "snakehead/core/text.h"

#include <string.h>

#include "snakehead/core/bytes.h"
#include "snakehead/core/unicode.h"

// -- code points -------------------------------------------------------------------------

size_t snk_utf8_offset(const char* t, size_t n, int64_t length, int64_t i)
{
    if ((uint64_t)length == n)   // all ASCII
        return (size_t)i;
    size_t at = 0;
    for (int64_t k = 0; k < i; ++k) {
        ++at;
        while (at < n && snk_utf8_is_continuation(t[at]))
            ++at;
    }
    return at;
}

snk_utf8_fault snk_utf8_scan(const char* s, size_t n, size_t* start, size_t* end)
{
    for (size_t i = *start; i < n;) {
        const unsigned char c = (unsigned char)s[i];
        if (c < 0x80) {
            ++i;
            continue;
        }
        size_t need;
        unsigned char lo = 0x80, hi = 0xBF;   // the second byte's range
        if (c >= 0xC2 && c <= 0xDF) {
            need = 1;
        } else if (c >= 0xE0 && c <= 0xEF) {
            need = 2;
            if (c == 0xE0)
                lo = 0xA0;
            else if (c == 0xED)
                hi = 0x9F;   // no surrogates
        } else if (c >= 0xF0 && c <= 0xF4) {
            need = 3;
            if (c == 0xF0)
                lo = 0x90;
            else if (c == 0xF4)
                hi = 0x8F;
        } else {
            *start = i;
            *end = i + 1;
            return SNK_UTF8_INVALID_START;
        }
        for (size_t k = 1; k <= need; ++k) {
            if (n - i <= k) {
                *start = i;
                *end = n;
                return SNK_UTF8_UNEXPECTED_END;
            }
            const unsigned char b = (unsigned char)s[i + k];
            if (b < (k == 1 ? lo : 0x80) || b > (k == 1 ? hi : 0xBF)) {
                *start = i;
                *end = i + k;
                return SNK_UTF8_INVALID_CONTINUATION;
            }
        }
        i += need + 1;
    }
    *start = *end = n;
    return SNK_UTF8_OK;
}

bool snk_utf8_has_surrogate(const char* t, size_t n)
{
    // the three-byte form ED A0..BF xx
    for (size_t i = 0; i < n; ++i) {
        const char* at = (const char*)memchr(t + i, 0xED, n - i);
        if (at == NULL)
            return false;
        i = (size_t)(at - t) + 1;
        if (i < n && (unsigned char)t[i] >= 0xA0)
            return true;
    }
    return false;
}

size_t snk_utf8_from_latin1(char* out, const char* s, size_t n)
{
    char* o = out;
    for (size_t i = 0; i < n; ++i) {
        const unsigned char c = (unsigned char)s[i];
        if (c < 0x80) {
            *o++ = (char)c;
        } else {
            *o++ = (char)(0xC0 | (c >> 6));
            *o++ = (char)(0x80 | (c & 0x3F));
        }
    }
    return (size_t)(o - out);
}

// -- str's questions of a text -----------------------------------------------------------

static uint16_t flags_at(const char* t, size_t n, size_t* at) { return snk_unicode_lookup(snk_utf8_decode(t, n, at))->flags; }

bool snk_text_all_have(const char* t, size_t n, uint16_t properties)
{
    if (n == 0)
        return false;
    for (size_t at = 0; at < n;)
        if ((flags_at(t, n, &at) & properties) == 0)
            return false;
    return true;
}

bool snk_text_cased_as(const char* t, size_t n, uint16_t cased, uint16_t other)
{
    bool any = false;
    for (size_t at = 0; at < n;) {
        const uint16_t flags = flags_at(t, n, &at);
        if (flags & other)
            return false;
        any = any || (flags & cased) != 0;
    }
    return any;
}

// uppercase and titlecase code points only after uncased ones, lowercase only after cased ones
bool snk_text_is_title(const char* t, size_t n)
{
    bool any = false, previous_cased = false;
    for (size_t at = 0; at < n;) {
        const uint16_t flags = flags_at(t, n, &at);
        if (flags & (SNK_UNICODE_UPPER | SNK_UNICODE_TITLE)) {
            if (previous_cased)
                return false;
            previous_cased = any = true;
        } else if (flags & SNK_UNICODE_LOWER) {
            if (!previous_cased)
                return false;
            previous_cased = any = true;
        } else {
            previous_cased = false;
        }
    }
    return any;
}

// XID_Start (or '_') first, XID_Continue after; keywords count, as in CPython
bool snk_text_is_identifier(const char* t, size_t n)
{
    if (n == 0)
        return false;
    size_t at = 0;
    if ((flags_at(t, n, &at) & SNK_UNICODE_XID_START) == 0)
        return false;
    while (at < n)
        if ((flags_at(t, n, &at) & SNK_UNICODE_XID_CONTINUE) == 0)
            return false;
    return true;
}

bool snk_text_is_space(const char* t, size_t n)
{
    if (n == 0)
        return false;
    for (size_t at = 0; at < n;)
        if (!snk_is_space(snk_utf8_decode(t, n, &at)))
            return false;
    return true;
}

// -- text made from text -----------------------------------------------------------------

#define CASED (SNK_UNICODE_LOWER | SNK_UNICODE_UPPER | SNK_UNICODE_TITLE)

// Whether the capital sigma from byte `start` to byte `next` is final: the nearest code point
// before it that is not case-ignorable is cased, and the nearest after it that is not
// case-ignorable is not cased, or there is none.
static bool final_sigma(const char* t, size_t n, size_t start, size_t next)
{
    bool before = false;
    for (size_t j = start; j > 0;) {
        j = snk_utf8_back(t, j);
        size_t at = j;
        const uint16_t flags = flags_at(t, n, &at);
        if ((flags & SNK_UNICODE_CASE_IGNORABLE) == 0) {
            before = (flags & CASED) != 0;
            break;
        }
    }
    if (!before)
        return false;
    for (size_t at = next; at < n;) {
        const uint16_t flags = flags_at(t, n, &at);
        if ((flags & SNK_UNICODE_CASE_IGNORABLE) == 0)
            return (flags & CASED) == 0;
    }
    return true;
}

// A full case mapping of c into out: a delta, or a run of snk_unicode_special. Its size.
static size_t mapped(char* out, uint32_t c, int32_t mapping, bool extended)
{
    if (!extended)
        return snk_utf8_encode(c + (uint32_t)mapping, out);
    const uint32_t m = (uint32_t)mapping;
    size_t size = 0;
    for (uint32_t k = 0; k < (m >> 24); ++k)
        size += snk_utf8_encode(snk_unicode_special[(m & 0xFFFFFF) + k], out + size);
    return size;
}

size_t snk_text_map_case(char* out, size_t room, const char* t, size_t n, snk_case how, snk_text_cursor* cursor)
{
    size_t size = 0, at = cursor->at;
    bool cased = cursor->cased;
    while (at < n && room - size >= SNK_PIECE_MIN) {
        const size_t start = at;
        const uint32_t c = snk_utf8_decode(t, n, &at);
        const snk_unicode_record* r = snk_unicode_lookup(c);
        snk_case to = how;
        switch (how) {
        case SNK_CASE_TITLE: to = cased ? SNK_CASE_LOWER : SNK_CASE_TITLE; break;
        case SNK_CASE_CAPITALIZE: to = start == 0 ? SNK_CASE_TITLE : SNK_CASE_LOWER; break;
        case SNK_CASE_SWAP:   // titlecase code points are kept
            to = r->flags & SNK_UNICODE_UPPER ? SNK_CASE_LOWER : r->flags & SNK_UNICODE_LOWER ? SNK_CASE_UPPER : SNK_CASE_SWAP;
            break;
        default: break;
        }
        cased = (r->flags & CASED) != 0;
        switch (to) {
        case SNK_CASE_UPPER: size += mapped(out + size, c, r->upper, (r->flags & SNK_UNICODE_EXT_UPPER) != 0); break;
        case SNK_CASE_TITLE: size += mapped(out + size, c, r->title, (r->flags & SNK_UNICODE_EXT_TITLE) != 0); break;
        case SNK_CASE_FOLD: size += mapped(out + size, c, r->fold, (r->flags & SNK_UNICODE_EXT_FOLD) != 0); break;
        case SNK_CASE_LOWER:
            if (c == 0x3A3)   // capital sigma: final or not
                size += snk_utf8_encode(final_sigma(t, n, start, at) ? 0x3C2 : 0x3C3, out + size);
            else
                size += mapped(out + size, c, r->lower, (r->flags & SNK_UNICODE_EXT_LOWER) != 0);
            break;
        default: size += snk_utf8_encode(c, out + size); break;
        }
    }
    cursor->at = at;
    cursor->cased = cased;
    return size;
}

size_t snk_text_repr(char* out, size_t room, const char* t, size_t n, char quote, snk_text_cursor* cursor)
{
    size_t size = 0, at = cursor->at;
    while (at < n && room - size >= SNK_PIECE_MIN) {
        const char b = t[at];
        if (b >= 0x20 && b < 0x7F) {
            if (b == quote || b == '\\')
                out[size++] = '\\';
            out[size++] = b;
            ++at;
            continue;
        }
        const size_t start = at;
        const uint32_t c = snk_utf8_decode(t, n, &at);
        if (c >= 0x80 && (snk_unicode_lookup(c)->flags & SNK_UNICODE_PRINTABLE) != 0)
            for (size_t i = start; i < at; ++i)
                out[size++] = t[i];
        else
            size += snk_escape(out + size, c);
    }
    cursor->at = at;
    return size;
}

SNK_FORCE_INLINE void strip(const char* t, size_t* begin, size_t* end, bool left, bool right)
{
    size_t a = *begin, b = *end;
    if (left) {
        while (a < b) {
            size_t next = a;
            if (!snk_is_space(snk_utf8_decode(t, b, &next)))
                break;
            a = next;
        }
    }
    if (right) {
        while (b > a) {
            const size_t start = snk_utf8_back(t, b);
            size_t at = start;
            if (!snk_is_space(snk_utf8_decode(t, b, &at)))
                break;
            b = start;
        }
    }
    *begin = a;
    *end = b;
}

void snk_text_strip(const char* t, size_t* begin, size_t* end, bool left, bool right) { strip(t, begin, end, left, right); }

// -- numbers -----------------------------------------------------------------------------

// Decimal digits come in runs of ten from 0 (a Unicode stability policy), so a digit's value is
// its place in its run (CPython's _PyUnicode_TransformDecimalAndSpaceToASCII).
size_t snk_text_ascii_digits(char* out, const char* t, size_t n)
{
    char* o = out;
    for (size_t at = 0; at < n;) {
        const size_t from = at;
        const uint32_t c = snk_utf8_decode(t, n, &at);
        if (c >= 0x80 && (snk_unicode_lookup(c)->flags & SNK_UNICODE_DECIMAL) != 0) {
            uint32_t first = c;
            while ((snk_unicode_lookup(first - 1)->flags & SNK_UNICODE_DECIMAL) != 0)
                --first;
            *o++ = (char)('0' + (c - first) % 10);
        } else {
            memcpy(o, t + from, at - from);
            o += at - from;
        }
    }
    return (size_t)(o - out);
}

// The magnitude and sign of a text's integer: with overflow, reading went on to its end, as a bad
// character after it is an error of syntax.
static snk_status signed_value(uint64_t magnitude, bool negative, bool overflow, int64_t* out)
{
    if (overflow)
        return SNK_ERR_RANGE;
    *out = (int64_t)(negative ? 0 - magnitude : magnitude);
    return SNK_OK;
}

// the largest magnitude of 64 bits: 2**63 for a negative value
static uint64_t magnitude_limit(bool negative) { return (uint64_t)INT64_MAX + (negative ? 1 : 0); }

snk_status snk_text_parse_int(const char* t, size_t n, int64_t* out)
{
    size_t at = 0, end = n;
    strip(t, &at, &end, true, true);
    bool negative = false;
    if (at < end && (t[at] == '+' || t[at] == '-'))
        negative = t[at++] == '-';
    if (at == end)
        return SNK_ERR_SYNTAX;
    const uint64_t limit = magnitude_limit(negative);
    uint64_t magnitude = 0;
    bool overflow = false;
    for (size_t i = at; i < end; ++i) {
        const char c = t[i];
        if (c == '_') {   // only between two digits, as in a literal
            if (i == at || i + 1 == end || !snk_ascii_is_digit(t[i + 1]) || !snk_ascii_is_digit(t[i - 1]))
                return SNK_ERR_SYNTAX;
            continue;
        }
        if (!snk_ascii_is_digit(c))
            return SNK_ERR_SYNTAX;
        const uint64_t digit = (uint64_t)(c - '0');
        if (magnitude > (limit - digit) / 10)
            overflow = true;
        else
            magnitude = magnitude * 10 + digit;
    }
    return signed_value(magnitude, negative, overflow, out);
}

snk_status snk_text_parse_int_base(const char* t, size_t n, int base, int64_t* out)
{
    if (base != 0 && (base < 2 || base > 36))
        return SNK_ERR_BASE;
    size_t at = 0, end = n;
    strip(t, &at, &end, true, true);
    bool negative = false;
    if (at < end && (t[at] == '+' || t[at] == '-'))
        negative = t[at++] == '-';
    // base 0: a prefix names the base; without one, an initial 0 allows only zeros (CPython's
    // "leading zeros in decimal integer literals are not permitted"). A base in 2..36 takes only
    // the prefix that names it, as CPython does (so int("0b1", 16) is 177).
    int effective = base == 0 ? 10 : base;
    bool only_zeros = false;
    bool after_prefix = false;
    if (at + 1 < end && t[at] == '0') {
        const char p = snk_ascii_to_lower(t[at + 1]);
        const int named = p == 'x' ? 16 : p == 'o' ? 8 : p == 'b' ? 2 : 0;
        if (named != 0 && (base == 0 || base == named)) {
            effective = named;
            at += 2;
            after_prefix = true;
        } else if (base == 0) {
            only_zeros = true;
        }
    }
    const uint64_t limit = magnitude_limit(negative);
    uint64_t magnitude = 0;
    bool overflow = false;
    bool any_nonzero = false;
    bool seen_digit = false;
    bool last_was_digit = after_prefix;   // an underscore may follow the prefix
    for (size_t i = at; i < end; ++i) {
        const char c = t[i];
        if (c == '_') {   // only between two digits, or after a prefix, as in a literal
            if (!last_was_digit || i + 1 == end)
                return SNK_ERR_SYNTAX;
            const int next = snk_ascii_digit_value(t[i + 1]);
            if (next < 0 || next >= effective)
                return SNK_ERR_SYNTAX;
            last_was_digit = false;
            continue;
        }
        const int d = snk_ascii_digit_value(c);
        if (d < 0 || d >= effective)
            return SNK_ERR_SYNTAX;
        seen_digit = true;
        any_nonzero = any_nonzero || d != 0;
        const uint64_t digit = (uint64_t)d;
        if (magnitude > (limit - digit) / (uint64_t)effective)
            overflow = true;
        else
            magnitude = magnitude * (uint64_t)effective + digit;
        last_was_digit = true;
    }
    if (!seen_digit || (only_zeros && any_nonzero))
        return SNK_ERR_SYNTAX;
    return signed_value(magnitude, negative, overflow, out);
}
