// SPDX-License-Identifier: MIT
// The runtime's core: runs of bytes, what bytes, bytearray and str are searched, stripped and
// converted by (runtime/src/core_bytes.cpp). A run is a pointer and a size, never ended by a NUL;
// the pointer may be null where the size is 0. Nothing here allocates: a result that is bytes goes
// into the caller's buffer.
#pragma once

#include "base.hpp"
#include "../low.hpp"

extern "C" {

// What a search returns when there is no match.
inline constexpr size_t snk_not_found = SIZE_MAX;

// The `np` bytes at `p` in the `n` at `s`: where the first match at `from` or after starts, where
// the last one does, and how many there are, none overlapping another (np > 0). With np 0 the
// first match is at `from`, when that is at most n, and the last at n.
// The time is linear in n: a long needle in a text that nearly matches at every place is found by the slower
// search of snk_bytes_find_long and its like.
SNK_OUT size_t snk_bytes_find_long(const char* s, size_t n, const char* p, size_t np, size_t from);
inline constexpr size_t snk_long_needle = 32;
inline size_t snk_bytes_find(const char* s, size_t n, const char* p, size_t np, size_t from)
{
    if (np == 0)
        return from <= n ? from : snk_not_found;
    if (from >= n || n - from < np)
        return snk_not_found;
    if (np >= snk_long_needle)
        return snk_bytes_find_long(s, n, p, np, from);
    const uint8_t first = snakehead::low::load<uint8_t>(p, 0);
    const size_t stop = n - np + 1;   // past the last place a match may start
    size_t at = from;
    if (np > 1 && stop - at >= 9) {   // eight places at a time, by the needle's first two bytes
        constexpr uint64_t ones = 0x0101010101010101u;
        const uint64_t one = ones * first, two = ones * snakehead::low::load<uint8_t>(p, 1);
        for (; stop - at >= 9; at += 8) {   // (the last of the eight has its second byte before the end)
            const uint64_t other = (snakehead::low::load_at<uint64_t>(s, at) ^ one) | (snakehead::low::load_at<uint64_t>(s, at + 1) ^ two);
            if (((other - ones) & ~other & ones * 0x80) == 0)
                continue;
            for (size_t k = at; k < at + 8; ++k)
                if (snakehead::low::load<uint8_t>(s, k) == first && snakehead::low::equal(snakehead::low::at(s, k), p, np))
                    return k;
        }
    }
    while (at < stop) {
        const size_t next = snakehead::low::find_byte(snakehead::low::at(s, at), first, stop - at);
        if (next == snakehead::low::none)
            return snk_not_found;
        at += next;
        if (np == 1 || snakehead::low::equal(snakehead::low::at(s, at), p, np))
            return at;
        ++at;
    }
    return snk_not_found;
}
// The first byte c at `from` (at most n) or after: a look at a few bytes, as the pieces a separator
// parts are short mostly, before the search is called.
SNK_LOW size_t snk_bytes_find_near(const char* s, size_t n, char c, size_t from)
{
    size_t at = from;
    const size_t close = n - from < 12 ? n : from + 12;
    for (; at < close; ++at)
        if (snakehead::low::load<char>(s, at) == c)
            return at;
    const size_t next = snakehead::low::find_byte(snakehead::low::at(s, at), static_cast<uint8_t>(c), n - at);
    return next == snakehead::low::none ? snk_not_found : at + next;
}
size_t snk_bytes_rfind(const char* s, size_t n, const char* p, size_t np);
int64_t snk_bytes_count(const char* s, size_t n, const char* p, size_t np);

// Copies n bytes, a short run without a call; the two may not overlap.
SNK_LOW void snk_bytes_copy(char* to, const char* from, size_t n)
{
    if (n > 16) {
        snakehead::low::copy(to, from, n);
    } else if (n >= 8) {   // (the two halves overlap)
        const uint64_t a = snakehead::low::load_at<uint64_t>(from, 0), b = snakehead::low::load_at<uint64_t>(from, n - 8);
        snakehead::low::store_at<uint64_t>(to, 0, a);
        snakehead::low::store_at<uint64_t>(to, n - 8, b);
    } else if (n >= 4) {
        const uint32_t a = snakehead::low::load_at<uint32_t>(from, 0), b = snakehead::low::load_at<uint32_t>(from, n - 4);
        snakehead::low::store_at<uint32_t>(to, 0, a);
        snakehead::low::store_at<uint32_t>(to, n - 4, b);
    } else if (n > 0) {
        const char a = snakehead::low::load<char>(from, 0), b = snakehead::low::load<char>(from, n / 2), c = snakehead::low::load<char>(from, n - 1);
        snakehead::low::store<char>(to, 0, a);
        snakehead::low::store<char>(to, n / 2, b);
        snakehead::low::store<char>(to, n - 1, c);
    }
}

// `count` times the nu bytes at `unit`, into count * nu bytes.
void snk_bytes_repeat(char* out, const char* unit, size_t nu, size_t count);

bool snk_bytes_is_ascii(const char* s, size_t n);

// -- ASCII -----------------------------------------------------------------------------------

inline bool snk_ascii_is_lower(char c) { return c >= 'a' && c <= 'z'; }
inline bool snk_ascii_is_upper(char c) { return c >= 'A' && c <= 'Z'; }
inline bool snk_ascii_is_letter(char c) { return static_cast<uint8_t>((c | 0x20) - 'a') < 26; }
inline bool snk_ascii_is_digit(char c) { return c >= '0' && c <= '9'; }
inline char snk_ascii_to_upper(char c) { return snk_ascii_is_lower(c) ? static_cast<char>(c - 32) : c; }
inline char snk_ascii_to_lower(char c) { return snk_ascii_is_upper(c) ? static_cast<char>(c + 32) : c; }
// bytes.isspace()'s bytes (CPython's Py_ISSPACE)
inline bool snk_ascii_is_space(char c) { return c == ' ' || (c >= '\t' && c <= '\r'); }

// The value of a digit in a base up to 36, or -1 when c is not one.
inline int snk_ascii_digit_value(char c)
{
    if (c >= '0' && c <= '9')
        return c - '0';
    if (c >= 'a' && c <= 'z')
        return c - 'a' + 10;
    if (c >= 'A' && c <= 'Z')
        return c - 'A' + 10;
    return -1;
}

// The n bytes at s with their ASCII letters in the other case, into out (n bytes; it may be s).
void snk_bytes_upper(char* out, const char* s, size_t n);
void snk_bytes_lower(char* out, const char* s, size_t n);

// strip(): what is left of the n bytes at s: ASCII whitespace taken off, or the bytes among the
// `nset` at `set`.
struct snk_range {
    size_t begin;
    size_t end;
};
inline snk_range snk_bytes_strip(const char* s, size_t n, bool left, bool right)
{
    snk_range r;
    r.begin = 0;
    r.end = n;
    while (left && r.begin < r.end && snk_ascii_is_space(snakehead::low::load<char>(s, r.begin)))
        r.begin += 1;
    while (right && r.end > r.begin && snk_ascii_is_space(snakehead::low::load<char>(s, r.end - 1)))
        r.end -= 1;
    return r;
}
snk_range snk_bytes_strip_set(const char* s, size_t n, const char* set, size_t nset, bool left, bool right);

// -- escapes ---------------------------------------------------------------------------------

// The escape repr() writes of code point c, and "backslashreplace" too but for the first three:
// \t, \n, \r, \xNN, \uNNNN or \UNNNNNNNN into out (snk_escape_max bytes hold any): its size.
inline constexpr size_t snk_escape_max = 10;
size_t snk_escape(char* out, uint32_t c);
size_t snk_escape_hex(char* out, uint32_t c);   // the last three forms only

// What a conversion in pieces wrote, and where the next piece starts: it is done at the text's end.
struct snk_piece {
    size_t size;
    size_t at;
};
// repr(bytes) between its quotes, which are `quote`, in pieces: from byte `at` on, while `room`
// bytes (4 at least) hold another byte's.
// `both` escapes a ' whatever the quote is, as a bytearray's repr does.
snk_piece snk_bytes_repr(char* out, size_t room, const char* s, size_t n, char quote, bool both, size_t at);

// -- hexadecimal -----------------------------------------------------------------------------

// bytes.hex(): 2 * n characters into out.
void snk_bytes_hex(char* out, const char* s, size_t n);
// bytes.fromhex() of a UTF-8 text: pairs of digits, ASCII whitespace between pairs, into out (n / 2
// bytes hold any result).
struct snk_unhexed {
    size_t size;         // the bytes made; with SNK_ERR_SYNTAX the position, in code points, of what
                         // is no digit
    snk_status status;   // SNK_ERR_SYNTAX, SNK_ERR_ODD_LENGTH (the text ends inside a pair)
};
snk_unhexed snk_bytes_from_hex(char* out, const char* text, size_t n);
// The pairs of digits that s starts with, a byte each into out (n / 2 bytes hold them): how many.
size_t snk_bytes_from_pairs(char* out, const char* s, size_t n);

// -- texts of a few of the standard modules -----------------------------------------------------

// binascii's quoted-printable: how many bytes were written. n bytes hold what is decoded, snk_qp_room(n) what is encoded
// (three for each byte, and three for a line's end after 24 of these).
size_t snk_qp_decode(char* out, const char* s, size_t n, bool header);
inline size_t snk_qp_room(size_t n) { return 3 * n + n / 8 + 8; }
size_t snk_qp_encode(char* out, const char* s, size_t n, bool quotetabs, bool istext, bool header);
// The value of n ASCII digits (18 at most), or -1.
int64_t snk_digits(const char* s, size_t n);
// hex(), oct() and bin() of an int, by their letter (x, o, b), into out (67 bytes hold it): its size.
size_t snk_radix_text(char* out, uint64_t magnitude, bool negative, char letter);
// posixpath.normpath() into out (n + 1 bytes hold it): its size.
size_t snk_posix_normpath(char* out, const char* s, size_t n);

}  // extern "C"
