// SPDX-License-Identifier: MIT
// The runtime's C core, bytes: searching, stripping and converting runs of bytes
// (snakehead/core/bytes.h).
#include "snakehead/core/bytes.h"

#include <string.h>

size_t snk_bytes_rfind(const char* s, size_t n, const char* p, size_t np)
{
    if (np > n)
        return SNK_NOT_FOUND;
    if (np == 0)
        return n;
    for (size_t at = n - np + 1; at-- > 0;)
        if (s[at] == p[0] && (np == 1 || memcmp(s + at + 1, p + 1, np - 1) == 0))
            return at;
    return SNK_NOT_FOUND;
}

int64_t snk_bytes_count(const char* s, size_t n, const char* p, size_t np)
{
    int64_t count = 0;
    if (n < np)
        return 0;
    const char* const last = s + (n - np);   // the last place a match may start
    while (s <= last) {
        s = (const char*)memchr(s, (unsigned char)p[0], (size_t)(last - s) + 1);
        if (s == NULL)
            break;
        if (memcmp(s, p, np) == 0) {
            ++count;
            s += np;
        } else {
            ++s;
        }
    }
    return count;
}

bool snk_bytes_is_ascii(const char* s, size_t n)
{
    size_t i = 0;
    for (; n - i >= sizeof(uint64_t); i += sizeof(uint64_t)) {
        uint64_t eight;
        memcpy(&eight, s + i, sizeof eight);
        if ((eight & UINT64_C(0x8080808080808080)) != 0)
            return false;
    }
    for (; i < n; ++i)
        if ((unsigned char)s[i] >= 0x80)
            return false;
    return true;
}

void snk_bytes_upper(char* out, const char* s, size_t n)
{
    for (size_t i = 0; i < n; ++i)
        out[i] = snk_ascii_to_upper(s[i]);
}

void snk_bytes_lower(char* out, const char* s, size_t n)
{
    for (size_t i = 0; i < n; ++i)
        out[i] = snk_ascii_to_lower(s[i]);
}

void snk_bytes_strip_set(const char* s, size_t* begin, size_t* end, const char* set, size_t nset, bool left, bool right)
{
    size_t a = *begin, b = *end;
    if (nset == 0)
        return;
    if (left)
        while (a < b && memchr(set, (unsigned char)s[a], nset) != NULL)
            ++a;
    if (right)
        while (b > a && memchr(set, (unsigned char)s[b - 1], nset) != NULL)
            --b;
    *begin = a;
    *end = b;
}

static const char digits[] = "0123456789abcdef";

size_t snk_escape_hex(char* out, uint32_t c)
{
    const int width = c < 0x100 ? 2 : c < 0x10000 ? 4 : 8;
    out[0] = '\\';
    out[1] = width == 2 ? 'x' : width == 4 ? 'u' : 'U';
    for (int i = 0; i < width; ++i)
        out[2 + i] = digits[(c >> (4 * (width - 1 - i))) & 15];
    return (size_t)width + 2;
}

size_t snk_escape(char* out, uint32_t c)
{
    if (c != '\t' && c != '\n' && c != '\r')
        return snk_escape_hex(out, c);
    out[0] = '\\';
    out[1] = c == '\t' ? 't' : c == '\n' ? 'n' : 'r';
    return 2;
}

size_t snk_bytes_repr(char* out, size_t room, const char* s, size_t n, char quote, size_t* at)
{
    size_t size = 0, i = *at;
    for (; i < n && room - size >= 4; ++i) {
        const unsigned char c = (unsigned char)s[i];
        if (c < 0x20 || c >= 0x7F) {
            size += snk_escape(out + size, c);
            continue;
        }
        if (s[i] == quote || s[i] == '\\')
            out[size++] = '\\';
        out[size++] = s[i];
    }
    *at = i;
    return size;
}

void snk_bytes_hex(char* out, const char* s, size_t n)
{
    for (size_t i = 0; i < n; ++i) {
        const unsigned char b = (unsigned char)s[i];
        *out++ = digits[b >> 4];
        *out++ = digits[b & 15];
    }
}

static int hex_value(char c)
{
    const int v = snk_ascii_digit_value(c);
    return v < 16 ? v : -1;
}

// CPython's _PyBytes_FromHex; a character that is not ASCII is refused before any other
snk_status snk_bytes_from_hex(char* out, size_t* size, const char* text, size_t n)
{
    size_t at = 0;
    if (!snk_bytes_is_ascii(text, n)) {
        while ((unsigned char)text[at] < 0x80)
            ++at;
        *size = at;   // (all before it is ASCII: a byte a code point)
        return SNK_ERR_SYNTAX;
    }
    char* o = out;
    for (;;) {
        while (at < n && snk_ascii_is_space(text[at]))
            ++at;
        if (at >= n)
            break;
        const int top = hex_value(text[at]);
        if (top < 0) {
            *size = at;
            return SNK_ERR_SYNTAX;
        }
        if (++at >= n) {
            *size = at;
            return SNK_ERR_ODD_LENGTH;
        }
        const int low = hex_value(text[at]);
        if (low < 0) {
            *size = at;
            return SNK_ERR_SYNTAX;
        }
        ++at;
        *o++ = (char)((top << 4) | low);
    }
    *size = (size_t)(o - out);
    return SNK_OK;
}
