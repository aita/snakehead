// SPDX-License-Identifier: MIT
// strs that grow in place (snakehead::own::append, compiler/ocaml/src/lower/eager.ml), the offsets an
// indexed str keeps after its text, and the one-character strs of static storage, against a
// std::u32string that is built the slow way.
// Built and run by tests/runtime_test.py; exits 0 when every check holds.
#include "snakehead/snakehead.hpp"

#include <cstdint>
#include <cstdio>
#include <string>
#include <vector>

using namespace snakehead;

namespace {

int failures = 0;

void expect(bool ok, const char* what)
{
    if (!ok && ++failures <= 20)
        std::printf("FAIL %s\n", what);
}

const char* const units[] = {"a", "\xc3\xa9", "\xe6\x97\xa5", "\xf0\x9f\x98\x80"};

// the text of code points pick(0), pick(1) ...
template <class F>
std::string utf8(std::int64_t n, F pick)
{
    std::string out;
    for (std::int64_t i = 0; i < n; ++i)
        out += units[pick(i)];
    return out;
}

template <class F>
void check(const str& s, std::int64_t n, F pick, const char* what)
{
    expect(s.size().value() == n, what);
    if (s.object() != nullptr)   // (null: an empty str of no object)
        expect(s.view().data()[s.view().size()] == '\0', what);
    // from the end, then the middle, then every one: the offsets are found in any order
    for (std::int64_t i = n - 1; i >= 0; i -= 37)
        expect(s[i] == units[pick(i)], what);
    for (std::int64_t i = n / 2; i < n; ++i)
        expect(s.unchecked(i).view() == units[pick(i)], what);
    for (std::int64_t i = 0; i < n; ++i)
        expect(s.unchecked(i).view() == units[pick(i)], what);
    for (std::int64_t i = 0; i + 5 < n; i += 11)
        expect(s.slice(i, i + 5).view() == utf8(5, [&](std::int64_t k) { return pick(i + k); }), what);
    expect(s.slice(0, n) == s, what);
}

}  // namespace

int main()
{
    const auto mixed = [](std::int64_t i) { return static_cast<int>((i * i + i / 3) % 4); };
    const auto late = [](std::int64_t i) { return i < 150 ? 0 : static_cast<int>(i % 4); };
    const auto ascii = [](std::int64_t) { return 0; };

    // made whole, at the lengths round the offsets' step
    for (std::int64_t n : {0, 1, 2, 63, 64, 65, 127, 128, 129, 191, 192, 193, 700}) {
        check(str(utf8(n, mixed)), n, mixed, "whole");
        check(str(utf8(n, late)), n, late, "whole, ASCII first");
        check(str(utf8(n, ascii)), n, ascii, "whole, ASCII");
        const std::int64_t k = n / 3;
        check(str(utf8(k, mixed)) + str(utf8(n - k, [&](std::int64_t i) { return mixed(i + k); })), n, mixed, "joined");
    }

    // grown a piece at a time, and shared at each length once
    for (std::int64_t stop = 0; stop <= 420; stop += 7) {
        str s;
        std::uint64_t room = 0;
        for (std::int64_t i = 0; i < stop; ++i)
            s = own::append(s, room, units[mixed(i)]);
        expect(room > s.view().size() || stop == 0, "room to spare");
        const str kept = own::share(s, room);
        expect(room == 0, "shared: no room");
        const void* const before = kept.object();
        s = own::append(s, room, str("tail"), "more");
        expect(s.object() != before, "a shared one is copied");
        check(kept, stop, mixed, "kept");
        expect(s.size().value() == stop + 8 && s.endswith("tailmore"), "copied");
    }

    // in place, and with itself as a piece
    {
        str s = "ab";
        std::uint64_t room = 0;
        s = own::append(s, room, "c");
        const void* const o = s.object();
        s = own::append(s, room, "d", s, "e");
        expect(s.object() == o, "in place");
        expect(s == "abcdabce", "itself");
        for (int k = 0; k < 12; ++k)
            s = own::append(s, room, s);
        expect(s.size().value() == 8 << 12 && s.slice(8 * 4095, 8 * 4096) == "abcdabce", "itself, grown");
        const void* const same = s.object();
        s = own::append(s, room, "");
        expect(s.object() == same, "nothing added");
    }

    // one character, and none: no cell made
    expect(str("a").object() == str("banana").unchecked(1).object(), "one-character strs are one object");
    expect(str("").object() == str("xy").slice(1, 1).object(), "and the empty one");
    expect(str(std::string_view("\0", 1)).size().value() == 1, "NUL");
    expect(str("\xc3\xa9").size().value() == 1, "one that is not ASCII");

    // a literal's object is made once; an array that changes, or is not filled, is read each time
    {
        const auto word = [] { return str("a literal, \xe6\x97\xa5"); };
        const str first = word();
        expect(first == str(std::string_view("a literal, \xe6\x97\xa5")) && first.size().value() == 12, "a literal");
#if !defined(SNAKEHEAD_GC_MINI)
        expect(first.object() == word().object(), "a literal: one object");
#endif
        char room[8] = "one";
        const char(&seen)[8] = room;
        expect(str(seen) == "one", "an array not filled");
        std::snprintf(room, sizeof room, "%s", "sevench");
        expect(str(seen) == "sevench", "an array filled");
        std::snprintf(room, sizeof room, "%s", "another");
        expect(str(seen) == "another", "an array changed");
        str s = word();
        std::size_t more = 0;
        s = own::append(s, more, " and more");
        expect(word().size().value() == 12 && first == word(), "a literal is not grown in place");
        collect();
        expect(word() == first, "a literal after a collection");
    }

    // join, against pieces added up
    {
        list<str> parts;
        std::string all;
        for (std::int64_t i = 0; i < 90; ++i) {
            const std::string p = utf8(i % 5, [&](std::int64_t k) { return mixed(i + k); });
            parts.append(str(p));
            all += (i > 0 ? "\xe3\x83\xbb" : "") + p;
        }
        const str j = str("\xe3\x83\xbb").join(parts);
        expect(j == str(all) && j.size() == str(all).size(), "join");
        for (std::int64_t i = 0; i < j.size().value(); ++i)
            expect(j[i] == str(all)[i], "an index of a join");
    }

    if (failures != 0)
        std::printf("str_grow: %d failures\n", failures);
    return failures == 0 ? 0 : 1;
}
