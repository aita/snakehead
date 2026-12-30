// SPDX-License-Identifier: MIT
// The runtime's core, bytes: searching, stripping and converting runs of bytes
// (snakehead/core/bytes.hpp).
#include "snakehead/core/bytes.hpp"

#include "snakehead/low.hpp"

namespace snakehead::core::bytes {

constexpr char hex_digits[17] = "0123456789abcdef";

SNK_FORCE_INLINE char get(const char* s, size_t i) { return low::load<char>(s, i); }
SNK_FORCE_INLINE void put(char* s, size_t i, char c) { low::store<char>(s, i, c); }

static int hex_value(char c)
{
    const int v = snk_ascii_digit_value(c);
    return v < 16 ? v : -1;
}

static snk_unhexed unhexed(size_t size, snk_status status)
{
    snk_unhexed r;
    r.size = size;
    r.status = status;
    return r;
}

// A text and a needle read from either end: with `back`, place 0 is the last byte.
struct sought {
    const char* s;
    size_t n;
    const char* p;
    size_t np;
    bool back;
};
SNK_FORCE_INLINE uint8_t text_at(sought q, size_t i) { return low::load<uint8_t>(q.s, q.back ? q.n - 1 - i : i); }
SNK_FORCE_INLINE uint8_t needle_at(sought q, size_t i) { return low::load<uint8_t>(q.p, q.back ? q.np - 1 - i : i); }

// The needle's greatest suffix, in the order of the bytes or in its opposite: where it starts, and its period
struct suffix {
    size_t start;
    size_t period;
};
static suffix greatest_suffix(sought q, bool opposite)
{
    suffix r;
    r.start = 0;
    r.period = 1;
    size_t other = 1, same = 0;   // the suffix it is compared with, and how many bytes of the two are the same
    while (other + same < q.np) {
        const uint8_t a = needle_at(q, other + same), b = needle_at(q, r.start + same);
        if (a == b) {
            same += 1;
            if (same == r.period) {
                other += same;
                same = 0;
            }
        } else if ((a < b) != opposite) {
            other += same + 1;
            same = 0;
            r.period = other - r.start;
        } else {
            r.start = other;
            other += 1;
            same = 0;
            r.period = 1;
        }
    }
    return r;
}

// The first match at `from` or after, by the two-way search of M. Crochemore and D. Perrin ("Two-way string-matching",
// 1991): at most 2 n comparisons and no memory. The needle is cut where one of its two greatest suffixes starts, the
// shorter; the part from the cut on is compared forwards, a mismatch moving the needle past it, then the part before.
static size_t find_two_way(sought q, size_t from)
{
    const suffix a = greatest_suffix(q, false), b = greatest_suffix(q, true);
    const size_t cut = a.start > b.start ? a.start : b.start;
    const size_t period = a.start > b.start ? a.period : b.period;
    bool periodic = cut + period <= q.np;   // the whole needle has the suffix's period
    for (size_t i = 0; periodic && i < cut; ++i)
        periodic = needle_at(q, i) == needle_at(q, i + period);
    const size_t longer = cut > q.np - cut ? cut : q.np - cut;
    const size_t step = periodic ? period : longer + 1;
    size_t known = 0;   // so many bytes of the needle match already, after a step of its period
    size_t at = from;
    while (q.n - at >= q.np) {
        size_t i = cut > known ? cut : known;
        while (i < q.np && needle_at(q, i) == text_at(q, at + i))
            ++i;
        if (i < q.np) {
            at += i - cut + 1;
            known = 0;
        } else {
            size_t left = cut;
            while (left > known && needle_at(q, left - 1) == text_at(q, at + left - 1))
                --left;
            if (left <= known)
                return at;
            at += step;
            known = periodic ? q.np - period : 0;
        }
        if (at > q.n)
            return snk_not_found;
    }
    return snk_not_found;
}

extern "C" {

// The plain search until it has compared more than 8 bytes for each it went on, and 4 needles beside; then the two-way
// one from there on. What a call costs is so in proportion to how far it went, and the calls of a count or a split,
// each from the last match on, cost the text's size together.
size_t snk_bytes_find_long(const char* s, size_t n, const char* p, size_t np, size_t from)
{
    const uint8_t first = low::load<uint8_t>(p, 0);
    const size_t stop = n - np + 1;   // past the last place a match may start
    size_t compared = 0;
    size_t at = from;
    while (at < stop) {
        const size_t next = low::find_byte(low::at(s, at), first, stop - at);
        if (next == low::none)
            return snk_not_found;
        at += next;
        size_t same = 1;
        while (same < np && np - same >= 8 && low::load_at<uint64_t>(s, at + same) == low::load_at<uint64_t>(p, same))
            same += 8;
        while (same < np && get(s, at + same) == get(p, same))
            ++same;
        if (same == np)
            return at;
        ++at;
        compared += same;
        if (compared > 8 * (at - from) + 4 * np) {
            sought q;
            q.s = s;
            q.n = n;
            q.p = p;
            q.np = np;
            q.back = false;
            return find_two_way(q, at);
        }
    }
    return snk_not_found;
}

size_t snk_bytes_rfind(const char* s, size_t n, const char* p, size_t np)
{
    if (np > n)
        return snk_not_found;
    if (np == 0)
        return n;
    const char first = get(p, 0);
    if (np < snk_long_needle) {
        for (size_t at = n - np + 1; at > 0; --at)
            if (get(s, at - 1) == first && (np == 1 || low::equal(low::at(s, at - 1), p, np)))
                return at - 1;
        return snk_not_found;
    }
    // a needle that may match in part at many places: as in snk_bytes_find_long
    size_t compared = 0;
    for (size_t at = n - np + 1; at > 0; --at) {
        size_t same = 0;
        while (same < np && get(s, at - 1 + same) == get(p, same))
            ++same;
        if (same == np)
            return at - 1;
        compared += same;
        if (compared > 8 * (n - np + 1 - at) + 4 * np) {
            sought q;
            q.s = s;
            q.n = at - 1 + np - 1;   // what is left for a match to be in
            q.p = p;
            q.np = np;
            q.back = true;
            const size_t found = q.n < np ? snk_not_found : find_two_way(q, 0);
            return found == snk_not_found ? found : q.n - np - found;
        }
    }
    return snk_not_found;
}

int64_t snk_bytes_count(const char* s, size_t n, const char* p, size_t np)
{
    if (n < np)
        return 0;
    if (np >= snk_long_needle) {
        int64_t found = 0;
        size_t from = snk_bytes_find(s, n, p, np, 0);
        while (from != snk_not_found) {
            ++found;
            from = snk_bytes_find(s, n, p, np, from + np);
        }
        return found;
    }
    const uint8_t first = low::load<uint8_t>(p, 0);
    const size_t stop = n - np + 1;   // past the last place a match may start
    int64_t count = 0;
    size_t at = 0;
    while (at < stop) {
        const size_t next = low::find_byte(low::at(s, at), first, stop - at);
        if (next == low::none)
            break;
        at += next;
        if (np == 1 || low::equal(low::at(s, at), p, np)) {
            ++count;
            at += np;
        } else {
            ++at;
        }
    }
    return count;
}

bool snk_bytes_is_ascii(const char* s, size_t n)
{
    size_t i = 0;
    for (; n - i >= 64; i += 64) {   // (a compiler makes vector instructions of it)
        uint64_t any = 0;
        for (size_t k = 0; k < 64; k += 8)
            any |= low::load_at<uint64_t>(s, i + k);
        if ((any & 0x8080808080808080u) != 0)
            return false;
    }
    for (; n - i >= 8; i += 8)
        if ((low::load_at<uint64_t>(s, i) & 0x8080808080808080u) != 0)
            return false;
    for (; i < n; ++i)
        if (low::load<uint8_t>(s, i) >= 0x80)
            return false;
    return true;
}

void snk_bytes_upper(char* out, const char* s, size_t n)
{
    for (size_t i = 0; i < n; ++i)
        put(out, i, snk_ascii_to_upper(get(s, i)));
}

void snk_bytes_lower(char* out, const char* s, size_t n)
{
    for (size_t i = 0; i < n; ++i)
        put(out, i, snk_ascii_to_lower(get(s, i)));
}

snk_range snk_bytes_strip_set(const char* s, size_t n, const char* set, size_t nset, bool left, bool right)
{
    snk_range r;
    r.begin = 0;
    r.end = n;
    while (left && r.begin < r.end && low::find_byte(set, low::load<uint8_t>(s, r.begin), nset) != low::none)
        r.begin += 1;
    while (right && r.end > r.begin && low::find_byte(set, low::load<uint8_t>(s, r.end - 1), nset) != low::none)
        r.end -= 1;
    return r;
}

size_t snk_escape_hex(char* out, uint32_t c)
{
    const size_t width = c < 0x100 ? 2 : c < 0x10000 ? 4 : 8;
    put(out, 0, '\\');
    put(out, 1, width == 2 ? 'x' : width == 4 ? 'u' : 'U');
    uint32_t left = c;
    for (size_t i = width; i > 0; --i) {
        put(out, 1 + i, hex_digits[left & 15]);
        left >>= 4;
    }
    return width + 2;
}

size_t snk_escape(char* out, uint32_t c)
{
    if (c != '\t' && c != '\n' && c != '\r')
        return snk_escape_hex(out, c);
    put(out, 0, '\\');
    put(out, 1, c == '\t' ? 't' : c == '\n' ? 'n' : 'r');
    return 2;
}

snk_piece snk_bytes_repr(char* out, size_t room, const char* s, size_t n, char quote, bool both, size_t start)
{
    size_t size = 0, i = start;
    for (; i < n && room - size >= 4; ++i) {
        const uint8_t b = low::load<uint8_t>(s, i);
        if (b < 0x20 || b >= 0x7F) {
            size += snk_escape(low::at(out, size), b);
            continue;
        }
        const char c = static_cast<char>(b);
        if (c == quote || c == '\\' || (both && c == '\'')) {
            put(out, size, '\\');
            ++size;
        }
        put(out, size, c);
        ++size;
    }
    snk_piece r;
    r.size = size;
    r.at = i;
    return r;
}

// (four bytes at a time, each digit in a byte of a word, by sums that carry into no other byte)
void snk_bytes_hex(char* out, const char* s, size_t n)
{
    const uint64_t ones = 0x0101010101010101u;
    size_t i = 0;
    for (; n - i >= 4; i += 4) {
        uint64_t x = low::load<uint8_t>(s, i) | static_cast<uint64_t>(low::load<uint8_t>(s, i + 1)) << 16
                     | static_cast<uint64_t>(low::load<uint8_t>(s, i + 2)) << 32 | static_cast<uint64_t>(low::load<uint8_t>(s, i + 3)) << 48;
        x = (x >> 4 | x << 8) & (ones * 15);
        x += ones * '0' + ((x + ones * 6) >> 4 & ones) * ('a' - '0' - 10);
        low::store_little(out, 2 * i, x);
    }
    for (; i < n; ++i) {
        const uint8_t b = low::load<uint8_t>(s, i);
        put(out, 2 * i, hex_digits[b >> 4]);
        put(out, 2 * i + 1, hex_digits[b & 15]);
    }
}

size_t snk_bytes_from_pairs(char* out, const char* s, size_t n)
{
    const uint64_t ones = 0x0101010101010101u;
    const size_t size = n / 2;
    size_t i = 0;
    for (; size - i >= 4; i += 4) {
        uint64_t x = low::load_little(s, 2 * i);
        if ((x & ones * 0x80) != 0)
            break;
        const uint64_t lower = x | ones * 32;
        const uint64_t digit = (x + ones * (0x80 - '0')) & ~(x + ones * (0x80 - '9' - 1));   // (in the top bit of each)
        const uint64_t letter = (lower + ones * (0x80 - 'a')) & ~(lower + ones * (0x80 - 'f' - 1));
        if (((digit | letter) & ones * 0x80) != ones * 0x80)
            break;
        x = (x & ones * 15) + (letter >> 7 & ones) * 9;
        x = (x << 4 | x >> 8) & 0x00FF00FF00FF00FFu;
        put(out, i, static_cast<char>(x));
        put(out, i + 1, static_cast<char>(x >> 16));
        put(out, i + 2, static_cast<char>(x >> 32));
        put(out, i + 3, static_cast<char>(x >> 48));
    }
    for (; i < size; ++i) {
        const int top = hex_value(get(s, 2 * i)), bottom = hex_value(get(s, 2 * i + 1));
        if (top < 0 || bottom < 0)
            break;
        put(out, i, static_cast<char>((top << 4) | bottom));
    }
    return i;
}

// CPython's _PyBytes_FromHex; a character that is not ASCII is refused before any other
snk_unhexed snk_bytes_from_hex(char* out, const char* text, size_t n)
{
    size_t at = 0;
    if (n % 2 == 0 && snk_bytes_from_pairs(out, text, n) == n / 2)   // (no spaces: most texts)
        return unhexed(n / 2, SNK_OK);
    if (!snk_bytes_is_ascii(text, n)) {
        while (low::load<uint8_t>(text, at) < 0x80)
            ++at;
        return unhexed(at, SNK_ERR_SYNTAX);   // (all before it is ASCII: a byte a code point)
    }
    size_t size = 0;
    while (true) {
        while (at < n && snk_ascii_is_space(get(text, at)))
            ++at;
        if (at >= n)
            return unhexed(size, SNK_OK);
        const int top = hex_value(get(text, at));
        if (top < 0)
            return unhexed(at, SNK_ERR_SYNTAX);
        ++at;
        if (at >= n)
            return unhexed(at, SNK_ERR_ODD_LENGTH);
        const int bottom = hex_value(get(text, at));
        if (bottom < 0)
            return unhexed(at, SNK_ERR_SYNTAX);
        ++at;
        put(out, size, static_cast<char>((top << 4) | bottom));
        ++size;
    }
}

// -- quoted-printable (CPython's Modules/binascii.c) --

size_t snk_qp_decode(char* out, const char* s, size_t n, bool header)
{
    size_t size = 0;
    size_t at = 0;
    while (at < n) {
        const char c = get(s, at);
        if (c == '=') {
            ++at;
            if (at >= n)
                break;
            const char d = get(s, at);
            if (d == '\n' || d == '\r') {   // a soft line break
                while (at < n && get(s, at) != '\n')
                    ++at;
                if (at < n)
                    ++at;
            } else if (d == '=') {   // (a broken case from a broken qp)
                put(out, size, '=');
                ++size;
                ++at;
            } else {
                const int top = hex_value(d), bottom = at + 1 < n ? hex_value(get(s, at + 1)) : -1;
                if (top >= 0 && bottom >= 0) {
                    put(out, size, static_cast<char>((top << 4) | bottom));
                    at += 2;
                } else {
                    put(out, size, '=');
                }
                ++size;
            }
        } else {
            put(out, size, header && c == '_' ? ' ' : c);
            ++size;
            ++at;
        }
    }
    return size;
}

static size_t qp_quoted(char* out, size_t size, uint8_t b)
{
    put(out, size, '=');
    put(out, size + 1, "0123456789ABCDEF"[b >> 4]);
    put(out, size + 2, "0123456789ABCDEF"[b & 15]);
    return size + 3;
}
static size_t qp_line_end(char* out, size_t size, bool soft, bool crlf)
{
    if (soft) {
        put(out, size, '=');
        ++size;
    }
    if (crlf) {
        put(out, size, '\r');
        ++size;
    }
    put(out, size, '\n');
    return size + 1;
}
// Whether the byte c with `next` after it (`last`: with none) is written as =XX
static bool qp_must_quote(uint8_t c, char next, bool last, size_t length, bool quotetabs, bool istext, bool header)
{
    if (c > 126 || c == '=' || (header && c == '_'))
        return true;
    if (c == '.' && length == 0)
        return last || next == '\n' || next == '\r' || next == '\0';
    if (c == '\r' || c == '\n')
        return !istext;
    if (c == '\t' || c == ' ')
        return last || quotetabs;
    return c < 33;
}
size_t snk_qp_encode(char* out, const char* s, size_t n, bool quotetabs, bool istext, bool header)
{
    const size_t longest = 76;
    const size_t first = snk_bytes_find(s, n, "\n", 1, 0);
    const bool crlf = first != snk_not_found && first > 0 && get(s, first - 1) == '\r';   // the line ends follow the first one's
    size_t size = 0;
    size_t length = 0;   // of the line under way
    size_t at = 0;
    while (at < n) {
        const uint8_t c = low::load<uint8_t>(s, at);
        const bool last = at + 1 == n;
        const char next = last ? '\0' : get(s, at + 1);
        if (qp_must_quote(c, next, last, length, quotetabs, istext, header)) {
            if (length + 3 >= longest) {
                size = qp_line_end(out, size, true, crlf);
                length = 0;
            }
            size = qp_quoted(out, size, c);
            ++at;
            length += 3;
        } else if (istext && (c == '\n' || (!last && c == '\r' && next == '\n'))) {
            length = 0;
            // protect against whitespace at the end of a line
            if (size > 0 && (get(out, size - 1) == ' ' || get(out, size - 1) == '\t'))
                size = qp_quoted(out, size - 1, low::load<uint8_t>(out, size - 1));
            size = qp_line_end(out, size, false, crlf);
            at += c == '\r' ? 2 : 1;
        } else {
            if (!last && next != '\n' && length + 1 >= longest) {
                size = qp_line_end(out, size, true, crlf);
                length = 0;
            }
            ++length;
            put(out, size, header && c == ' ' ? '_' : static_cast<char>(c));
            ++size;
            ++at;
        }
    }
    return size;
}

int64_t snk_digits(const char* s, size_t n)
{
    int64_t value = 0;
    for (size_t i = 0; i < n; ++i) {
        const char c = get(s, i);
        if (!snk_ascii_is_digit(c))
            return -1;
        value = value * 10 + (c - '0');
    }
    return value;
}

size_t snk_radix_text(char* out, uint64_t magnitude, bool negative, char letter)
{
    const unsigned shift = letter == 'x' ? 4 : letter == 'o' ? 3 : 1;
    size_t n = 1;
    for (uint64_t left = magnitude >> shift; left != 0; left >>= shift)
        ++n;
    const size_t before = negative ? 3 : 2, size = before + n;
    put(out, 0, '-');
    put(out, before - 2, '0');
    put(out, before - 1, letter);
    for (size_t i = size; i > before; --i) {
        const unsigned digit = static_cast<unsigned>(magnitude & ((1u << shift) - 1));
        put(out, i - 1, static_cast<char>(digit < 10 ? '0' + digit : 'a' + (digit - 10)));
        magnitude >>= shift;
    }
    return size;
}

size_t snk_posix_normpath(char* out, const char* s, size_t n)
{
    size_t slashes = 0;
    while (slashes < n && get(s, slashes) == '/')
        ++slashes;
    const size_t root = slashes == 2 ? 2 : slashes != 0 ? 1 : 0;   // (two are a root of their own)
    low::fill(out, '/', root);
    size_t size = root;
    size_t kept = root;   // what no ".." takes away: the root, or the ".." a relative path starts with
    size_t at = slashes;
    while (at < n) {
        size_t end = at;
        while (end < n && get(s, end) != '/')
            ++end;
        const size_t part = end - at;
        const char* const from = low::at(s, at);
        at = end + 1;
        if (part == 0 || (part == 1 && get(from, 0) == '.'))
            continue;
        const bool up = part == 2 && get(from, 0) == '.' && get(from, 1) == '.';
        if (up && size > kept) {
            while (size > kept && get(out, size - 1) != '/')
                --size;
            if (size > root && get(out, size - 1) == '/')
                --size;   // (the slash before it)
            continue;
        }
        if (up && root != 0)
            continue;
        if (size > root) {
            put(out, size, '/');
            ++size;
        }
        low::copy(low::at(out, size), from, part);
        size += part;
        if (up)
            kept = size;
    }
    if (size == 0) {
        put(out, 0, '.');
        size = 1;
    }
    return size;
}

void snk_bytes_repeat(char* out, const char* unit, size_t nu, size_t count)
{
    const size_t size = nu * count;
    if (size == 0)
        return;
    if (nu == 1) {
        low::fill(out, low::load<uint8_t>(unit, 0), count);
        return;
    }
    low::copy(out, unit, nu);
    size_t done = nu;
    while (done < size) {   // what is there already, again
        const size_t more = size - done < done ? size - done : done;
        low::copy(low::at(out, done), out, more);
        done += more;
    }
}

}  // extern "C"

}  // namespace snakehead::core::bytes
