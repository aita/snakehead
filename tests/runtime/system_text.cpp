// The core's text and bytes (snakehead/core/text.hpp, bytes.hpp; docs/design/c-core.md) through their
// own interface: results that come in pieces are the same whatever the room, searches and positions
// at their edges, the UTF-8 scan, and the statuses with what is written beside them. str's and
// bytes' methods against CPython are the corpus's. Built and run by tests/runtime_test.py; exits 0
// when every check holds.
#include "snakehead/core/message.hpp"
#include "snakehead/core/bytes.hpp"
#include "snakehead/core/text.hpp"
#include "snakehead/core/unicode.hpp"
#include "snakehead/low.hpp"
#include "snakehead/str.hpp"
#include "../../runtime/src/message.hpp"

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <functional>
#include <string>
#include <string_view>
#include <vector>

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
    for (const snk_case how : {SNK_CASE_UPPER, SNK_CASE_LOWER, SNK_CASE_FOLD, SNK_CASE_TITLE, SNK_CASE_CAPITALIZE, SNK_CASE_SWAP}) {
        const auto map = [&](std::size_t room) {
            bool cased = false;
            return pieces(room, t.size(), [&](char* out, std::size_t& at) {
                const snk_case_piece p = snk_text_map_case(out, room, t.data(), t.size(), how, at, cased);
                at = p.at;
                cased = p.cased;
                return p.size;
            });
        };
        const std::string whole = map(t.size() * 12 + snk_piece_min);
        for (std::size_t room = snk_piece_min; room < 60; ++room)
            expect(map(room) == whole, "a case mapping does not depend on its pieces");
        expect(whole != t && snk_utf8_length(whole.data(), whole.size()) >= snk_utf8_length(t.data(), t.size()), "a mapping maps");
    }
    const auto text_repr = [&](std::size_t room) {
        return pieces(room, t.size(), [&](char* out, std::size_t& at) {
            const snk_piece p = snk_text_repr(out, room, t.data(), t.size(), '\'', at);
            at = p.at;
            return p.size;
        });
    };
    const auto bytes_repr = [&](std::size_t room, bool both = false) {
        return pieces(room, t.size(), [&](char* out, std::size_t& at) {
            const snk_piece p = snk_bytes_repr(out, room, t.data(), t.size(), '"', both, at);
            at = p.at;
            return p.size;
        });
    };
    const std::string whole = text_repr(t.size() * 10 + snk_piece_min), raw = bytes_repr(t.size() * 4 + 4);
    expect(whole.find("\\'\"\\\\\\t\\n\\x01\\x7f\\x85\\ud800\\U000e0001\xE6\xBC\xA2") != std::string::npos, "repr's escapes");
    expect(raw.find("'\\\"\\\\\\t\\n\\x01\\x7f\\xc2\\x85") != std::string::npos, "the escapes of bytes");
    expect(bytes_repr(t.size() * 4 + 4, true).find("\\'\\\"") != std::string::npos, "a bytearray's repr escapes both quotes");
    for (std::size_t room = snk_piece_min; room < 60; ++room)
        expect(text_repr(room) == whole && bytes_repr(room) == raw, "a repr does not depend on its pieces");
}

// Long needles, among them those that nearly match at every place: the slower search takes over (core_bytes.cpp)
void long_searches()
{
    std::uint64_t seed = 7;
    const auto next = [&](std::size_t n) {
        seed = seed * 6364136223846793005u + 1442695040888963407u;
        return static_cast<std::size_t>((seed >> 33) % n);
    };
    for (int k = 0; k < 3000; ++k) {
        std::string unit, needle, text;
        for (std::size_t i = next(9) + 1; i > 0; --i)
            unit += static_cast<char>('a' + next(3));
        while (needle.size() < 32 + next(60))
            needle += unit;
        if (next(2) != 0)
            needle[next(needle.size())] = 'b';
        for (const std::size_t n = next(3000); text.size() < n;)
            text += next(9) == 0 ? needle : next(2) != 0 ? needle.substr(0, next(needle.size())) : unit;
        const std::string_view t = text, p = needle;
        const std::size_t from = next(text.size() + 2);
        std::int64_t count = 0;
        for (std::size_t at = t.find(p); at != std::string_view::npos; at = t.find(p, at + p.size()))
            ++count;
        expect(snk_bytes_find(t.data(), t.size(), p.data(), p.size(), from) == t.find(p, from), "the first match of a long needle");
        expect(snk_bytes_rfind(t.data(), t.size(), p.data(), p.size()) == t.rfind(p), "the last match of a long needle");
        expect(snk_bytes_count(t.data(), t.size(), p.data(), p.size()) == count, "the matches of a long needle");
    }
    // (a product of the two sizes, 10**11, would not end in this test's time)
    const std::string text(1000000, 'a'), front = "b" + std::string(200000, 'a'), back = std::string(200000, 'a') + "b";
    for (const std::string& p : {front, back}) {
        expect(snk_bytes_find(text.data(), text.size(), p.data(), p.size(), 0) == snk_not_found, "a long needle that is not there");
        expect(snk_bytes_rfind(text.data(), text.size(), p.data(), p.size()) == snk_not_found, "nor from the end");
    }
    // many matches, each after a run that nearly matches: the time of a count is the text's, not the matches' times it
    std::string runs;
    while (runs.size() < 8000000)
        runs += std::string(11200, 'a') + "b";
    const std::string p = std::string(5599, 'a') + "b";
    const std::int64_t matches = static_cast<std::int64_t>(runs.size() / 11201);
    expect(snk_bytes_count(runs.data(), runs.size(), p.data(), p.size()) == matches, "a count of long needles");
    std::int64_t from_the_end = 0;
    for (std::size_t to = runs.size(), at; (at = snk_bytes_rfind(runs.data(), to, p.data(), p.size())) != snk_not_found; to = at)
        ++from_the_end;
    expect(from_the_end == matches, "the same from the end");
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
    expect(snk_bytes_find(nullptr, 0, "", 0, 0) == 0 && snk_bytes_find(nullptr, 0, "a", 1, 0) == snk_not_found, "searches of nothing");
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
        const snk_utf8_check r = snk_utf8_scan(c.bytes.data(), c.bytes.size(), 0);
        expect(r.fault == c.fault && r.start == c.start && r.end == c.end,
               "the ill-formed sequence CPython's decoder reports");
        // the same at every place of a word, behind and before sequences of every size
        for (const std::string_view unit : {"a", "\xC3\xA9", "\xE6\xBC\xA2", "\xF0\x9F\x98\x80", "a\xE6\xBC\xA2", "\xC3\xA9zz\xF0\x9F\x98\x80"})
            for (std::size_t before = 0; before < 20; ++before)
                for (std::size_t after = 0; after < 10; ++after) {
                    std::string t;
                    for (std::size_t k = 0; k < before; ++k)
                        t += unit;
                    const std::size_t at = t.size();
                    t += c.bytes;
                    if (c.fault != SNK_UTF8_UNEXPECTED_END)
                        for (std::size_t k = 0; k < after; ++k)
                            t += unit;
                    const snk_utf8_check w = snk_utf8_scan(t.data(), t.size(), 0);
                    const bool whole = c.fault == SNK_UTF8_OK;
                    expect(w.fault == c.fault && w.start == (whole ? t.size() : at + c.start) && w.end == (whole ? t.size() : at + c.end)
                               && w.count == snk_utf8_length(t.data(), w.start),
                           "and wherever it is, with the code points before it");
                }
    }
    // every sequence of one lead byte and three others of a few kinds, alone and in a word's middle
    for (int lead = 0; lead < 256; ++lead)
        for (const char x : {'\x41', '\x80', '\x8F', '\x90', '\x9F', '\xA0', '\xBF', '\xC3'})
            for (const char y : {'\x41', '\x80', '\xBF', '\xE3'})
                for (const char z : {'\x41', '\x80', '\xBF'}) {
                    const std::string one{static_cast<char>(lead), x, y, z}, in = "abc" + one + "abcdefgh";
                    const snk_utf8_check r = snk_utf8_scan(one.data(), 4, 0), w = snk_utf8_scan(in.data(), in.size(), 0);   // (bytes; words)
                    if (r.fault != SNK_UTF8_OK && r.fault != SNK_UTF8_UNEXPECTED_END)
                        expect(w.fault == r.fault && w.start == r.start + 3 && w.end == r.end + 3 && w.count == r.count + 3, "bytes and words agree");
                    else if (r.fault == SNK_UTF8_OK)
                        expect(w.fault == SNK_UTF8_OK && w.count == r.count + 11, "bytes and words agree on what is valid");
                }
    expect(snk_utf8_has_surrogate("a\xED\xA0\x80", 4) && !snk_utf8_has_surrogate("\xED\x9F\xBF\xED", 4), "a surrogate");
    for (std::uint32_t c : {0u, 0x7Fu, 0x80u, 0x7FFu, 0x800u, 0xD800u, 0xFFFFu, 0x10000u, 0x10FFFFu}) {
        char out[snk_utf8_max];
        const std::size_t n = snk_utf8_encode(c, out, 0);
        const snk_utf8_point p = snk_utf8_decode(out, n, 0);
        expect(p.code == c && p.next == n && snk_utf8_back(out, n) == 0, "a code point there and back");
    }
    expect(snk_unicode_flags(0xFFFFFFFFu) == 0 && (snk_unicode_flags('A') & SNK_UNICODE_UPPER) != 0, "records of any value");
}

void messages()
{
    char ours[64], theirs[64];
    for (const std::int64_t v : {std::int64_t{0}, std::int64_t{-1}, std::int64_t{42}, INT64_MIN, INT64_MAX, std::int64_t{0xD800}}) {
        for (const int digits : {1, 2, 4, 8, 16}) {
            snk_message m = snk_message_on(ours, sizeof ours);
            snk_message_text(&m, "v ", 2);
            snk_message_signed(&m, v);
            snk_message_text(&m, "/", 1);
            snk_message_unsigned(&m, static_cast<std::uint64_t>(v));
            snk_message_text(&m, "/", 1);
            snk_message_hex(&m, static_cast<std::uint64_t>(v) & 0xFFFF, digits);
            const int n = std::snprintf(theirs, sizeof theirs, "v %lld/%llu/%0*llx", static_cast<long long>(v), static_cast<unsigned long long>(v), digits,
                                        static_cast<unsigned long long>(v) & 0xFFFF);
            expect(m.size == static_cast<std::size_t>(n) && std::string_view(ours) == theirs, "a message is snprintf's");
        }
    }
    // every size of the array: whole characters, a NUL, and nothing after what did not fit
    const std::string_view text = "a\u00e9\u6f22\U0001f600z";
    for (std::size_t room = 0; room < 20; ++room) {
        std::string there(24, '#');
        snk_message m = snk_message_on(there.data(), room);
        snk_message_text(&m, text.data(), text.size());
        snk_message_text(&m, "!", 1);
        const std::string whole = std::string(text) + "!";
        std::size_t n = room == 0 ? 0 : (std::min)(whole.size(), room - 1);
        while (n > 0 && n < whole.size() && snk_utf8_is_continuation(whole[n]))
            --n;
        const bool ended = room == 0 || there[n] == '\0';
        expect(m.size == n && there.compare(0, n, whole, 0, n) == 0 && ended && there.find_first_not_of('#', room) == std::string::npos,
               "a message is cut between characters, inside its array");
    }
    // bytes that are no UTF-8 are cut where the room ends; a character is still whole
    const std::string stray(30, '\x83');
    for (std::size_t room = 1; room < 20; ++room) {
        char there[24];
        snk_message m = snk_message_on(there, room);
        snk_message_text(&m, stray.data(), stray.size());
        expect(m.size == room - 1 && std::string_view(there) == stray.substr(0, room - 1), "stray bytes fill the array");
    }
    expect(snk_message_cut("ab\x83\x83\x83\x83z", 5) == 5 && snk_message_cut("ab\x83\x83\x83\x83z", 6) == 6 && snk_message_cut("\x83\x83", 1) == 1
               && snk_message_cut("a\U0001f600", 4) == 1 && snk_message_cut("a\U0001f600", 1) == 1 && snk_message_cut("ab", 0) == 0,
           "where a cut text ends");
}

// the parts of a message (runtime/src/message.hpp)
namespace detail = snakehead::detail;
template <class T>
concept Writable = requires(snk_message& m, const T& v) { detail::put(m, v); };
static_assert(Writable<int> && Writable<std::uint64_t> && Writable<char> && Writable<const char*> && Writable<std::string> && Writable<std::string_view>
              && Writable<char[4]> && Writable<detail::Hex> && Writable<detail::Start>);
static_assert(!Writable<bool> && !Writable<double> && !Writable<float> && !Writable<std::byte> && !Writable<snk_status> && !Writable<const void*>);

void message_parts()
{
    char out[64];
    const auto is = [&](std::size_t n, std::string_view wanted) { return std::string_view(out, n) == wanted && out[n] == '\0'; };
    const char* const none = nullptr;
    expect(is(detail::message(out, "n ", 7, ' ', std::int8_t{-8}, ' ', std::uint8_t{200}, ' ', INT64_MIN, ' ', UINT64_MAX), "n 7 -8 200 -9223372036854775808 18446744073709551615"),
           "a message's numbers");
    expect(is(detail::message(out, none, std::string("s"), std::string_view("v")), "(null)sv"), "a message's texts");
    expect(is(detail::message(out, detail::Hex{0}, ' ', detail::Hex{0xAB, 4}, ' ', detail::Hex{UINT64_MAX, 2}), "0 00ab ffffffffffffffff"), "a message's hexadecimal");
    expect(is(detail::message(out, detail::Start{"abc", 3}, '|', detail::Start{"abc", 2}, '|', detail::Start{"abc", 0}, '|', detail::Start{"", 0}, '|',
                              detail::Start{"a\u6f22b", 3}, '|', detail::Start{"a\u6f22b", 4}, '|', detail::Start{"\x83\x83\x83\x83\x83\x83", 5}),
              "abc|ab|||a|a\u6f22|\x83\x83\x83\x83\x83"),
           "a message's first characters");
#if defined(_WIN32)   // (as CPython's %p there: all the digits, upper case)
    const std::string address = sizeof(void*) == 8 ? "0x000000000000ABCD" : "0x0000ABCD";
#else
    const std::string address = "0xabcd";
#endif
    expect(detail::address_text(snakehead::low::pointer(0xABCD)) == address, "an address");
}

void statuses()
{
    const auto parse = [](std::string_view t, int base, std::int64_t& v) {
        const snk_parsed p = base == 10 ? snk_text_parse_int(t.data(), t.size()) : snk_text_parse_int_base(t.data(), t.size(), base);
        v = p.value;
        return p.status;
    };
    std::int64_t v = 7;
    expect(parse(" -9223372036854775808\n", 10, v) == SNK_OK && v == INT64_MIN, "the least int64");
    v = 7;
    expect(parse("9223372036854775808", 10, v) == SNK_ERR_RANGE && v == 0, "past 64 bits, the value 0");
    expect(parse("99999999999999999999x", 10, v) == SNK_ERR_SYNTAX && parse("", 10, v) == SNK_ERR_SYNTAX && parse("1__0", 10, v) == SNK_ERR_SYNTAX,
           "syntax comes before the range");
    expect(parse("1", 1, v) == SNK_ERR_BASE && parse("1", 37, v) == SNK_ERR_BASE, "a base that is none");
    expect(parse("0x_fF", 0, v) == SNK_OK && v == 255 && parse("0b1", 16, v) == SNK_OK && v == 177 && parse("012", 0, v) == SNK_ERR_SYNTAX, "prefixes");
    char out[16];
    const auto unhex = [&](std::string_view t) { return snk_bytes_from_hex(out, t.data(), t.size()); };
    expect(unhex(" 0a Ff").status == SNK_OK && unhex(" 0a Ff").size == 2 && out[0] == 10 && out[1] == '\xFF', "hexadecimal");
    expect(unhex("0a 1").status == SNK_ERR_ODD_LENGTH, "half a pair");
    expect(unhex("0a g1").status == SNK_ERR_SYNTAX && unhex("0a g1").size == 3, "where the bad digit is");
    expect(unhex("zz\xC3\xA9").status == SNK_ERR_SYNTAX && unhex("zz\xC3\xA9").size == 2, "a character that is not ASCII first");
}

// Places counted in code points, forward and back, against one counted a byte at a time; words;
// short copies and searches
void places()
{
    std::string t;
    for (int i = 0; i < 12; ++i)
        t += i % 3 == 0 ? "abcdefghij" : i % 3 == 1 ? "\xE6\xBC\xA2\xE5\xAD\x97" : "\xC3\xA9x\xF0\x9F\x98\x80";
    std::vector<std::size_t> starts;
    for (std::size_t i = 0; i < t.size(); ++i)
        if (!snk_utf8_is_continuation(t[i]))
            starts.push_back(i);
    starts.push_back(t.size());
    const std::size_t n = starts.size() - 1;
    bool ok = snk_utf8_length(t.data(), t.size()) == static_cast<std::int64_t>(n);
    for (std::size_t i = 0; i <= n; ++i) {
        ok = ok && snk_utf8_backward(t.data(), t.size(), static_cast<std::int64_t>(n - i)) == starts[i];
        for (std::size_t j = i; j <= n; ++j)
            ok = ok && snk_utf8_forward(t.data(), t.size(), starts[i], static_cast<std::int64_t>(j - i)) == starts[j];
    }
    expect(ok, "places in code points");
    const auto word = [](std::string_view x, bool last) {
        const snk_range r = snk_text_strip_word(x.data(), x.size(), last);
        return x.substr(r.begin, r.end - r.begin);
    };
    expect(word("ab\xE3\x80\x80 c", false) == "\xE3\x80\x80 c" && word("a \xC3\xA9z", true) == "a " && word("ab", false).empty() && word("ab", true).empty()
               && word(" a", false) == " a" && word("", true).empty(), "a text less a word");
    for (std::size_t size = 0; size < 40; ++size) {
        std::string from(size, 'a'), to(size + 1, '#');
        for (std::size_t i = 0; i < size; ++i)
            from[i] = static_cast<char>('0' + i);
        snk_bytes_copy(to.data(), from.data(), size);
        expect(to == from + "#", "a short copy, and no byte more");
        for (std::size_t at = 0; at <= size; ++at)
            for (const char c : {'0', '7', 'F', '#'})
                expect(snk_bytes_find_near(from.data(), size, c, at) == std::string_view(from).find(c, at), "a byte near");
    }
}

// snakehead/low.hpp's operations that no part of the core uses yet
void operations()
{
    namespace low = snakehead::low;
    expect(low::add_overflow<std::int64_t>(INT64_MAX, 1).overflow && low::add_overflow<std::int64_t>(INT64_MAX, 1).value == INT64_MIN, "a sum that wraps");
    expect(!low::sub_overflow<std::int64_t>(-1, INT64_MAX).overflow && low::sub_overflow<std::uint64_t>(0, 1).overflow, "differences");
    expect(low::mul_overflow<std::int64_t>(INT64_MIN, -1).overflow && low::mul_overflow<std::uint64_t>(3, 5).value == 15, "products");
    const low::Wide w = low::mul_wide(UINT64_MAX, UINT64_MAX);
    expect(w.lo == 1 && w.hi == UINT64_MAX - 1, "the 128-bit product");
    expect(low::count_zeros(std::uint32_t{0}) == 32 && low::count_zeros(std::uint32_t{1}) == 31 && low::count_zeros(std::uint64_t{0}) == 64
               && low::count_zeros(std::uint64_t{1} << 40) == 23 && low::count_ones(UINT64_MAX) == 64 && low::count_ones(0x8001) == 2, "bits counted");
    expect(low::byte_swap(std::uint32_t{0x01020304}) == 0x04030201u && low::byte_swap(std::uint64_t{0x0102030405060708}) == 0x0807060504030201u, "bytes swapped");
    expect(low::double_of(low::bits_of(-1.5)) == -1.5 && low::bits_of(1.0) == 0x3FF0000000000000u, "a double's bits");
    unsigned char raw[16] = {};
    low::store_at<std::uint32_t>(raw, 3, 0xAABBCCDDu);
    expect(low::load_at<std::uint32_t>(raw, 3) == 0xAABBCCDDu && raw[2] == 0 && raw[7] == 0, "a load and a store of no alignment");
    low::copy(nullptr, nullptr, 0);
    low::fill(nullptr, 1, 0);
    expect(low::equal(nullptr, nullptr, 0) && low::find_byte(nullptr, 1, 0) == low::none, "no bytes, no pointer");
    expect(low::pointer(low::address(raw)) == raw && low::at(raw, 16) == raw + 16, "addresses");
    std::uint32_t a = 5;
    expect(low::fetch_add<std::uint32_t>(&a, 2, low::Order::relaxed) == 5 && low::fetch_or<std::uint32_t>(&a, 8, low::Order::acq_rel) == 7
               && low::fetch_and<std::uint32_t>(&a, 12, low::Order::release) == 15 && low::exchange<std::uint32_t>(&a, 1, low::Order::seq_cst) == 12, "atomics");
    const low::Exchanged<std::uint32_t> no = low::compare_exchange<std::uint32_t>(&a, 9, 2, low::Order::seq_cst, low::Order::relaxed);
    const low::Exchanged<std::uint32_t> yes = low::compare_exchange<std::uint32_t>(&a, 1, 2, low::Order::seq_cst, low::Order::relaxed);
    expect(!no.done && no.found == 1 && yes.done && low::atomic_load(&a, low::Order::acquire) == 2, "compare and exchange");
    low::fence(low::Order::seq_cst);
    low::atomic_store<std::uint32_t>(&a, 3, low::Order::release);
    expect(a == 3, "an atomic store");
}

}  // namespace

int main()
{
    in_pieces();
    searches();
    long_searches();
    messages();
    message_parts();
    scans();
    statuses();
    places();
    operations();
    std::printf("system_text: %d failures\n", failures);
    return failures == 0 ? 0 : 1;
}
