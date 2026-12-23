// SPDX-License-Identifier: MIT
// The runtime's C core: runs of bytes, what bytes, bytearray and str are searched, stripped and
// converted by (runtime/src/core/bytes.c). A run is a pointer and a size, never ended by a NUL;
// the pointer may be null where the size is 0. Nothing here allocates: a result that is bytes goes
// into the caller's buffer.
#ifndef SNAKEHEAD_CORE_BYTES_H
#define SNAKEHEAD_CORE_BYTES_H

#include <string.h>

#include "base.h"

SNK_BEGIN_DECLS

// What a search returns when there is no match.
#define SNK_NOT_FOUND SIZE_MAX

// The `np` bytes at `p` in the `n` at `s`: where the first match at `from` or after starts, where
// the last one does, and how many there are, none overlapping another (np > 0). With np 0 the
// first match is at `from`, when that is at most n, and the last at n.
SNK_INLINE size_t snk_bytes_find(const char* s, size_t n, const char* p, size_t np, size_t from)
{
    if (np == 0)
        return from <= n ? from : SNK_NOT_FOUND;
    if (from >= n || n - from < np)
        return SNK_NOT_FOUND;
    const char* at = s + from;
    const char* const last = s + (n - np);   // the last place a match may start
    do {
        at = (const char*)memchr(at, (unsigned char)p[0], (size_t)(last - at) + 1);
        if (at == NULL)
            return SNK_NOT_FOUND;
        if (memcmp(at, p, np) == 0)
            return (size_t)(at - s);
        ++at;
    } while (at <= last);
    return SNK_NOT_FOUND;
}
size_t snk_bytes_rfind(const char* s, size_t n, const char* p, size_t np);
int64_t snk_bytes_count(const char* s, size_t n, const char* p, size_t np);

bool snk_bytes_is_ascii(const char* s, size_t n);

// -- ASCII -----------------------------------------------------------------------------------

SNK_INLINE bool snk_ascii_is_lower(char c) { return c >= 'a' && c <= 'z'; }
SNK_INLINE bool snk_ascii_is_upper(char c) { return c >= 'A' && c <= 'Z'; }
SNK_INLINE bool snk_ascii_is_digit(char c) { return c >= '0' && c <= '9'; }
SNK_INLINE char snk_ascii_to_upper(char c) { return snk_ascii_is_lower(c) ? (char)(c - 32) : c; }
SNK_INLINE char snk_ascii_to_lower(char c) { return snk_ascii_is_upper(c) ? (char)(c + 32) : c; }
// bytes.isspace()'s bytes (CPython's Py_ISSPACE)
SNK_INLINE bool snk_ascii_is_space(char c) { return c == ' ' || (c >= '\t' && c <= '\r'); }

// The value of a digit in a base up to 36, or -1 when c is not one.
SNK_INLINE int snk_ascii_digit_value(char c)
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

// strip(): what is left of s, from *begin to *end (0 and n before): ASCII whitespace taken off, or
// the bytes among the `nset` at `set`.
SNK_INLINE void snk_bytes_strip(const char* s, size_t* begin, size_t* end, bool left, bool right)
{
    size_t a = *begin, b = *end;
    if (left)
        while (a < b && snk_ascii_is_space(s[a]))
            ++a;
    if (right)
        while (b > a && snk_ascii_is_space(s[b - 1]))
            --b;
    *begin = a;
    *end = b;
}
void snk_bytes_strip_set(const char* s, size_t* begin, size_t* end, const char* set, size_t nset, bool left, bool right);

// -- escapes ---------------------------------------------------------------------------------

// The escape repr() writes of code point c, and "backslashreplace" too but for the first three:
// \t, \n, \r, \xNN, \uNNNN or \UNNNNNNNN into out (SNK_ESCAPE_MAX bytes hold any): its size.
#define SNK_ESCAPE_MAX 10
size_t snk_escape(char* out, uint32_t c);
size_t snk_escape_hex(char* out, uint32_t c);   // the last three forms only

// repr(bytes) between its quotes, which are `quote`, in pieces: from byte *at on, which moves to
// n, while `room` bytes (4 at least) hold another byte's; how many it wrote.
size_t snk_bytes_repr(char* out, size_t room, const char* s, size_t n, char quote, size_t* at);

// -- hexadecimal -----------------------------------------------------------------------------

// bytes.hex(): 2 * n characters into out.
void snk_bytes_hex(char* out, const char* s, size_t n);
// bytes.fromhex() of a UTF-8 text: pairs of digits, ASCII whitespace between pairs, into out (n / 2
// bytes hold any result), *size of them. SNK_ERR_SYNTAX: *size is the position, in code points, of
// the character that is no digit; SNK_ERR_ODD_LENGTH: the text ends inside a pair.
snk_status snk_bytes_from_hex(char* out, size_t* size, const char* text, size_t n);

SNK_END_DECLS

#endif
