// The C core's text and bytes (snakehead/core/text.h, bytes.h; docs/design/c-core.md) through their
// C interface: results that come in pieces are the same whatever the room, searches and positions
// at their edges, the UTF-8 scan, and the statuses with what is written beside them. str's and
// bytes' methods against CPython are the corpus's. Built and run by tests/runtime_test.py; exits 0
// when every check holds.
#include "snakehead/core/bytes.h"
#include "snakehead/core/text.h"
#include "snakehead/core/unicode.h"

#include <cstdint>
#include <cstdio>
#include <functional>
#include <string>
#include <string_view>

namespace {

int failures = 0;

void expect(bool ok, const char* what)
{
    if (!ok) {
        ++failures;
        std::fprintf(stderr, "FAIL: %s\n", what);
    }
}

// a conversion in pieces, `room` bytes at a time, each byte past the room watched
std::string pieces(std::size_t room, std::size_t size, const std::function<std::size_t(char*, std::size_t&)>& piece)
{
    std::string out, buffer(room + 8, '\x5A');
    for (std::size_t at = 0; at < size;) {
        const std::size_t before = at;
        const std::size_t n = piece(buffer.data(), at);
        expect(n <= room && at > before && buffer.substr(room) == std::string(8, '\x5A'), "a piece fits its room and goes on");
        if (at <= before)
            break;
        out.append(buffer, 0, n);
    }
    return out;
}

void in_pieces()
{
    // every length of mapping and escape: a final sigma, the longest special casings, a lone
    // surrogate, quotes and controls
    std::string t;
    for (int i = 0; i < 40; ++i)
        t += "aZ \xCE\xA3\xCE\xAF\xCF\x83\xCF\x85\xCF\x86\xCE\xBF\xCE\xA3 \xCE\x90\xEF\xAC\x83\xC5\x89\xC7\x85\xF0\x90\x90\x80'\"\\\t\n\x01\x7F\xC2\x85\xED\xA0\x80\xF3\xA0\x80\x81\xE6\xBC\xA2";
    for (snk_case how = SNK_CASE_UPPER; how <= SNK_CASE_SWAP; ++how) {
        const auto map = [&](std::size_t room) {
            snk_text_cursor c{};
            return pieces(room, t.size(), [&](char* out, std::size_t& at) {
                const std::size_t n = snk_text_map_case(out, room, t.data(), t.size(), how, &c);
                at = c.at;
                return n;
            });
        };
        const std::string whole = map(t.size() * 12 + SNK_PIECE_MIN);
        for (std::size_t room = SNK_PIECE_MIN; room < 60; ++room)
            expect(map(room) == whole, "a case mapping does not depend on its pieces");
        expect(whole != t && snk_utf8_length(whole.data(), whole.size()) >= snk_utf8_length(t.data(), t.size()), "a mapping maps");
    }
    const auto text_repr = [&](std::size_t room) {
        snk_text_cursor c{};
        return pieces(room, t.size(), [&](char* out, std::size_t& at) {
            const std::size_t n = snk_text_repr(out, room, t.data(), t.size(), '\'', &c);
            at = c.at;
            return n;
        });
    };
    const auto bytes_repr = [&](std::size_t room) {
        return pieces(room, t.size(), [&](char* out, std::size_t& at) { return snk_bytes_repr(out, room, t.data(), t.size(), '"', &at); });
    };
    const std::string whole = text_repr(t.size() * 10 + SNK_PIECE_MIN), raw = bytes_repr(t.size() * 4 + 4);
    expect(whole.find("\\'\"\\\\\\t\\n\\x01\\x7f\\x85\\ud800\\U000e0001\xE6\xBC\xA2") != std::string::npos, "repr's escapes");
    expect(raw.find("'\\\"\\\\\\t\\n\\x01\\x7f\\xc2\\x85") != std::string::npos, "the escapes of bytes");
    for (std::size_t room = SNK_PIECE_MIN; room < 60; ++room)
        expect(text_repr(room) == whole && bytes_repr(room) == raw, "a repr does not depend on its pieces");
}

void searches()
{
    const std::string_view s = "abababa";
    const auto find = [&](std::string_view p, std::size_t from) { return snk_bytes_find(s.data(), s.size(), p.data(), p.size(), from); };
    const auto rfind = [&](std::string_view p) { return snk_bytes_rfind(s.data(), s.size(), p.data(), p.size()); };
    const auto count = [&](std::string_view p) { return snk_bytes_count(s.data(), s.size(), p.data(), p.size()); };
    for (const std::string_view p : {"", "a", "b", "ba", "aba", "abababa", "abababab", "c", "bb"}) {
        for (std::size_t from = 0; from <= s.size() + 1; ++from)
            expect(find(p, from) == s.find(p, from), "find is std::string_view's");
        expect(rfind(p) == s.rfind(p), "rfind is std::string_view's");
    }
    expect(count("aba") == 2 && count("a") == 4 && count("c") == 0 && count("abababab") == 0, "matches that do not overlap");
    expect(snk_bytes_find(nullptr, 0, "", 0, 0) == 0 && snk_bytes_find(nullptr, 0, "a", 1, 0) == SNK_NOT_FOUND, "searches of nothing");
    for (std::size_t n = 0; n < 40; ++n) {
        std::string a(n, 'x');
        expect(snk_bytes_is_ascii(a.data(), n), "ASCII");
        for (std::size_t i = 0; i < n; ++i) {
            a[i] = '\x80';
            expect(!snk_bytes_is_ascii(a.data(), n), "one byte that is not ASCII, at any place");
            a[i] = 'x';
        }
    }
}

void scans()
{
    struct Case {
        std::string_view bytes;
        snk_utf8_fault fault;
        std::size_t start, end;
    };
    for (const Case& c : {Case{"", SNK_UTF8_OK, 0, 0}, Case{"a\xC3\xA9\xE6\xBC\xA2\xF0\x9F\x98\x80", SNK_UTF8_OK, 10, 10},
                          Case{"ab\x80", SNK_UTF8_INVALID_START, 2, 3}, Case{"\xC1\x80", SNK_UTF8_INVALID_START, 0, 1},
                          Case{"\xF5\x80", SNK_UTF8_INVALID_START, 0, 1}, Case{"\xE6\xBC", SNK_UTF8_UNEXPECTED_END, 0, 2},
                          Case{"\xE6\xBCz", SNK_UTF8_INVALID_CONTINUATION, 0, 2}, Case{"\xED\xA0\x80", SNK_UTF8_INVALID_CONTINUATION, 0, 1},
                          Case{"\xE0\x9F\x80", SNK_UTF8_INVALID_CONTINUATION, 0, 1}, Case{"\xF4\x90\x80\x80", SNK_UTF8_INVALID_CONTINUATION, 0, 1},
                          Case{"\xF0\x90\x80", SNK_UTF8_UNEXPECTED_END, 0, 3}}) {
        std::size_t start = 0, end = 0;
        expect(snk_utf8_scan(c.bytes.data(), c.bytes.size(), &start, &end) == c.fault && start == c.start && end == c.end,
               "the ill-formed sequence CPython's decoder reports");
    }
    expect(snk_utf8_has_surrogate("a\xED\xA0\x80", 4) && !snk_utf8_has_surrogate("\xED\x9F\xBF\xED", 4), "a surrogate");
    for (std::uint32_t c : {0u, 0x7Fu, 0x80u, 0x7FFu, 0x800u, 0xD800u, 0xFFFFu, 0x10000u, 0x10FFFFu}) {
        char out[SNK_UTF8_MAX];
        const std::size_t n = snk_utf8_encode(c, out);
        std::size_t at = 0;
        expect(snk_utf8_decode(out, n, &at) == c && at == n && snk_utf8_back(out, n) == 0, "a code point there and back");
    }
    expect(snk_unicode_lookup(0xFFFFFFFFu)->flags == 0 && (snk_unicode_lookup('A')->flags & SNK_UNICODE_UPPER) != 0, "records of any value");
}

void statuses()
{
    const auto parse = [](std::string_view t, int base, std::int64_t& v) {
        return base == 10 ? snk_text_parse_int(t.data(), t.size(), &v) : snk_text_parse_int_base(t.data(), t.size(), base, &v);
    };
    std::int64_t v = 7;
    expect(parse(" -9223372036854775808\n", 10, v) == SNK_OK && v == INT64_MIN, "the least int64");
    v = 7;
    expect(parse("9223372036854775808", 10, v) == SNK_ERR_RANGE && v == 7, "past 64 bits, nothing written");
    expect(parse("99999999999999999999x", 10, v) == SNK_ERR_SYNTAX && parse("", 10, v) == SNK_ERR_SYNTAX && parse("1__0", 10, v) == SNK_ERR_SYNTAX,
           "syntax comes before the range");
    expect(parse("1", 1, v) == SNK_ERR_BASE && parse("1", 37, v) == SNK_ERR_BASE, "a base that is none");
    expect(parse("0x_fF", 0, v) == SNK_OK && v == 255 && parse("0b1", 16, v) == SNK_OK && v == 177 && parse("012", 0, v) == SNK_ERR_SYNTAX, "prefixes");
    char out[16];
    std::size_t size = 0;
    expect(snk_bytes_from_hex(out, &size, " 0a Ff", 6) == SNK_OK && size == 2 && out[0] == 10 && out[1] == '\xFF', "hexadecimal");
    expect(snk_bytes_from_hex(out, &size, "0a 1", 4) == SNK_ERR_ODD_LENGTH, "half a pair");
    expect(snk_bytes_from_hex(out, &size, "0a g1", 5) == SNK_ERR_SYNTAX && size == 3, "where the bad digit is");
    expect(snk_bytes_from_hex(out, &size, "zz\xC3\xA9", 4) == SNK_ERR_SYNTAX && size == 2, "a character that is not ASCII first");
}

}  // namespace

int main()
{
    in_pieces();
    searches();
    scans();
    statuses();
    std::printf("core_text: %d failures\n", failures);
    return failures == 0 ? 0 : 1;
}
