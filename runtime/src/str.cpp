// Snakehead runtime, str: construction, the methods, repr(), float().
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <algorithm>
#include <charconv>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <string_view>
#include <vector>
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/str.hpp"
#endif
#include "unicode_data.hpp"

namespace snakehead {

const Descriptor StrObject::descriptor{"str", nullptr, sizeof(StrObject)};

namespace {

bool continuation(char b) { return (static_cast<unsigned char>(b) & 0xC0) == 0x80; }

std::int64_t code_points(std::string_view t)
{
    std::int64_t n = 0;
    for (const char b : t)
        n += continuation(b) ? 0 : 1;
    return n;
}

// The byte offset of code point i, 0 <= i <= length.
std::size_t offset_of(std::string_view t, std::int64_t length, std::int64_t i)
{
    if (length == static_cast<std::int64_t>(t.size()))   // all ASCII
        return static_cast<std::size_t>(i);
    std::size_t at = 0;
    for (std::int64_t k = 0; k < i; ++k) {
        ++at;
        while (at < t.size() && continuation(t[at]))
            ++at;
    }
    return at;
}

// The code point starting at byte `at`, which moves past it.
char32_t decode(std::string_view t, std::size_t& at)
{
    const auto b = static_cast<unsigned char>(t[at++]);
    if (b < 0x80)
        return b;
    int extra = b >= 0xF0 ? 3 : (b >= 0xE0 ? 2 : 1);
    char32_t c = b & (0x3F >> extra);
    for (; extra > 0 && at < t.size(); --extra)
        c = (c << 6) | (static_cast<unsigned char>(t[at++]) & 0x3F);
    return c;
}

// The start of the code point that ends at byte `end`.
std::size_t back(std::string_view t, std::size_t end)
{
    std::size_t at = end - 1;
    while (at > 0 && continuation(t[at]))
        --at;
    return at;
}

// UTF-8; a lone surrogate (from chr) in the three-byte form.
void encode(char32_t c, std::string& out)
{
    if (c < 0x80) {
        out += static_cast<char>(c);
    } else if (c < 0x800) {
        out += static_cast<char>(0xC0 | (c >> 6));
        out += static_cast<char>(0x80 | (c & 0x3F));
    } else if (c < 0x10000) {
        out += static_cast<char>(0xE0 | (c >> 12));
        out += static_cast<char>(0x80 | ((c >> 6) & 0x3F));
        out += static_cast<char>(0x80 | (c & 0x3F));
    } else {
        out += static_cast<char>(0xF0 | (c >> 18));
        out += static_cast<char>(0x80 | ((c >> 12) & 0x3F));
        out += static_cast<char>(0x80 | ((c >> 6) & 0x3F));
        out += static_cast<char>(0x80 | (c & 0x3F));
    }
}

// str.isspace() for one code point: Python's whitespace.
bool is_space(char32_t c)
{
    return (c >= 0x09 && c <= 0x0D) || (c >= 0x1C && c <= 0x20) || c == 0x85 || c == 0xA0 || c == 0x1680 ||
           (c >= 0x2000 && c <= 0x200A) || c == 0x2028 || c == 0x2029 || c == 0x202F || c == 0x205F ||
           c == 0x3000;
}

// Code points that repr() escapes (see str.hpp): those str.isprintable() rejects.
bool escaped_in_repr(char32_t c) { return (unicode::record(c).flags & unicode::printable) == 0; }

template <class Member>
std::string_view strip_view(std::string_view t, bool left, bool right, Member member)
{
    std::size_t begin = 0, end = t.size();
    if (left) {
        while (begin < end) {
            std::size_t next = begin;
            if (!member(decode(t, next)))
                break;
            begin = next;
        }
    }
    if (right) {
        while (end > begin) {
            std::size_t start = back(t, end), at = start;
            if (!member(decode(t, at)))
                break;
            end = start;
        }
    }
    return t.substr(begin, end - begin);
}

std::vector<char32_t> decode_all(std::string_view t)
{
    std::vector<char32_t> out;
    for (std::size_t at = 0; at < t.size();)
        out.push_back(decode(t, at));
    return out;
}

str strip_chars(std::string_view t, std::string_view chars, bool left, bool right)
{
    const std::vector<char32_t> set = decode_all(chars);
    return str(strip_view(t, left, right, [&](char32_t c) {
        for (const char32_t s : set)
            if (s == c)
                return true;
        return false;
    }));
}

}  // namespace

str::str(const char* text) : str(std::string_view(text)) {}

namespace {

// A new str object: one allocation, the bytes and a NUL after the header.
StrObject* new_str(std::string_view text)
{
    void* p = allocate(sizeof(StrObject) + text.size() + 1);
    Object* typed = detail::typed_cell<StrObject>(p);   // the cell is zeroed: the NUL is there
    if (ctx().marking)
        born_grey(typed);
    auto* o = detail::construct_typed<StrObject>(p);
    o->size = text.size();
    std::memcpy(o->data(), text.data(), text.size());
    o->length = code_points(text);
    return o;
}

}  // namespace

str::str(std::string text) : o_(new_str(text)) {}

str::str(std::string_view text) : o_(new_str(text)) {}

std::string str::text() const { return std::string(view()); }

std::string_view str::view() const
{
    return o_ != nullptr ? std::string_view(o_->data(), o_->size) : std::string_view();
}

str str::unchecked(std::int64_t i) const
{
    const std::string_view t = view();
    const std::size_t start = offset_of(t, size().value(), i);
    std::size_t end = start + 1;
    while (end < t.size() && continuation(t[end]))
        ++end;
    return str(t.substr(start, end - start));
}

str str::slice(Int start, Int stop) const
{
    const std::int64_t n = size().value();
    const auto clamp = [n](std::int64_t i) {
        if (i < 0)
            i += n;
        return i < 0 ? 0 : (i > n ? n : i);
    };
    const std::int64_t a = clamp(start.value()), b = clamp(stop.value());
    if (b <= a)
        return str(std::string_view());
    const std::string_view t = view();
    const std::size_t from = offset_of(t, n, a);
    return str(t.substr(from, offset_of(t, n, b) - from));
}

bool str::contains(const str& part) const { return view().find(part.view()) != std::string_view::npos; }
bool str::startswith(const str& prefix) const { return view().starts_with(prefix.view()); }
bool str::endswith(const str& suffix) const { return view().ends_with(suffix.view()); }

Int str::find(const str& part) const
{
    const std::size_t at = view().find(part.view());
    return at == std::string_view::npos ? -1 : code_points(view().substr(0, at));
}

Int str::count(const str& part) const
{
    const std::string_view t = view(), p = part.view();
    if (p.empty())
        return size().value() + 1;
    std::int64_t n = 0;
    for (std::size_t at = t.find(p); at != std::string_view::npos; at = t.find(p, at + p.size()))
        ++n;
    return n;
}

str str::replace(const str& old, const str& replacement) const
{
    const std::string_view t = view(), o = old.view(), r = replacement.view();
    std::string out;
    if (o.empty()) {   // "ab".replace("", "-") is "-a-b-"
        out += r;
        for (std::size_t at = 0; at < t.size();) {
            const std::size_t start = at;
            decode(t, at);
            out += t.substr(start, at - start);
            out += r;
        }
        return str(std::move(out));
    }
    std::size_t from = 0;
    for (std::size_t at = t.find(o); at != std::string_view::npos; at = t.find(o, from)) {
        out += t.substr(from, at - from);
        out += r;
        from = at + o.size();
    }
    out += t.substr(from);
    return str(std::move(out));
}

str str::strip() const { return str(strip_view(view(), true, true, is_space)); }
str str::lstrip() const { return str(strip_view(view(), true, false, is_space)); }
str str::rstrip() const { return str(strip_view(view(), false, true, is_space)); }
str str::strip(const str& chars) const { return strip_chars(view(), chars.view(), true, true); }
str str::lstrip(const str& chars) const { return strip_chars(view(), chars.view(), true, false); }
str str::rstrip(const str& chars) const { return strip_chars(view(), chars.view(), false, true); }

list<str> str::split() const
{
    const std::string_view t = view();
    list<str> out;
    std::size_t at = 0;
    while (at < t.size()) {
        std::size_t start = at;
        while (start < t.size()) {   // skip whitespace
            std::size_t next = start;
            if (!is_space(decode(t, next)))
                break;
            start = next;
        }
        if (start == t.size())
            break;
        std::size_t end = start;
        while (end < t.size()) {
            std::size_t next = end;
            if (is_space(decode(t, next)))
                break;
            end = next;
        }
        out.append(str(t.substr(start, end - start)));
        at = end;
    }
    return out;
}

list<str> str::split_on(const str& separator) const
{
    const std::string_view t = view(), s = separator.view();
    list<str> out;
    std::size_t from = 0;
    for (std::size_t at = t.find(s); at != std::string_view::npos; at = t.find(s, from)) {
        out.append(str(t.substr(from, at - from)));
        from = at + s.size();
    }
    out.append(str(t.substr(from)));
    return out;
}

str str::join(const list<str>& parts) const
{
    std::string out;
    bool first = true;
    for (const str& part : parts) {
        if (!first)
            out += view();
        out += part.view();
        first = false;
    }
    return str(std::move(out));
}

str operator+(const str& a, const str& b)
{
    std::string out;
    out.reserve(a.view().size() + b.view().size());
    out += a.view();
    out += b.view();
    return str(std::move(out));
}

str repeat(const str& s, std::int64_t times)
{
    std::string out;
    if (times > 0) {
        out.reserve(s.view().size() * static_cast<std::size_t>(times));
        for (std::int64_t i = 0; i < times; ++i)
            out += s.view();
    }
    return str(std::move(out));
}

str repr(const str& s)
{
    const std::string_view t = s.view();
    const bool double_quotes =
        t.find('\'') != std::string_view::npos && t.find('"') == std::string_view::npos;
    const char quote = double_quotes ? '"' : '\'';
    std::string out(1, quote);
    for (std::size_t at = 0; at < t.size();) {
        const char32_t c = decode(t, at);
        char buf[16];
        if (c == static_cast<char32_t>(quote) || c == '\\') {
            out += '\\';
            out += static_cast<char>(c);
        } else if (c == '\t') {
            out += "\\t";
        } else if (c == '\n') {
            out += "\\n";
        } else if (c == '\r') {
            out += "\\r";
        } else if (c < 0x20 || c == 0x7F) {
            std::snprintf(buf, sizeof buf, "\\x%02x", static_cast<unsigned>(c));
            out += buf;
        } else if (c < 0x7F) {
            out += static_cast<char>(c);
        } else if (escaped_in_repr(c)) {
            if (c <= 0xFF)
                std::snprintf(buf, sizeof buf, "\\x%02x", static_cast<unsigned>(c));
            else if (c <= 0xFFFF)
                std::snprintf(buf, sizeof buf, "\\u%04x", static_cast<unsigned>(c));
            else
                std::snprintf(buf, sizeof buf, "\\U%08x", static_cast<unsigned>(c));
            out += buf;
        } else {
            encode(c, out);
        }
    }
    out += quote;
    return str(std::move(out));
}

str chr_unchecked(std::int64_t code)
{
    std::string out;
    encode(static_cast<char32_t>(code), out);
    return str(std::move(out));
}

std::uint64_t hash_key(const str& s)
{
    std::uint64_t h = 0xcbf29ce484222325ULL;   // FNV-1a
    for (const char b : s.view()) {
        h ^= static_cast<unsigned char>(b);
        h *= 0x100000001b3ULL;
    }
    return hash_key(Int(static_cast<std::int64_t>(h)));
}

const char* assertion_text(const str& message, int line)
{
    static std::string text;
    (void)line;
    text = message.text();
    return text.c_str();
}

const char* assertion_text(int line)
{
    (void)line;
    return "";
}

// -- ASCII helpers, padding, rfind, chars ---------------------------------------------------

namespace {

bool ascii_lower(char c) { return c >= 'a' && c <= 'z'; }
bool ascii_upper(char c) { return c >= 'A' && c <= 'Z'; }
bool ascii_digit(char c) { return c >= '0' && c <= '9'; }
char to_upper(char c) { return ascii_lower(c) ? static_cast<char>(c - 32) : c; }
char to_lower(char c) { return ascii_upper(c) ? static_cast<char>(c + 32) : c; }

std::string repeated(const std::string& unit, std::int64_t n)
{
    std::string out;
    for (std::int64_t k = 0; k < n; ++k)
        out += unit;
    return out;
}

}  // namespace

// -- case and class methods on any text (CPython's unicodeobject.c, with its tables) -------

namespace {

using unicode::Record;

constexpr std::uint16_t cased_flags = unicode::lower | unicode::upper | unicode::title;

bool is_cased(char32_t c) { return (unicode::record(c).flags & cased_flags) != 0; }
bool is_case_ignorable(char32_t c) { return (unicode::record(c).flags & unicode::case_ignorable) != 0; }

// A full case mapping of c: a delta, or (with the record's ext_* flag) a run of `special`.
void append_mapping(std::string& out, char32_t c, std::int32_t mapping, bool extended)
{
    if (!extended) {
        encode(static_cast<char32_t>(static_cast<std::int32_t>(c) + mapping), out);
        return;
    }
    const auto m = static_cast<std::uint32_t>(mapping);
    for (std::uint32_t k = 0; k < (m >> 24); ++k)
        encode(unicode::special[(m & 0xFFFFFF) + k], out);
}

void append_upper(std::string& out, char32_t c)
{
    const Record& r = unicode::record(c);
    append_mapping(out, c, r.upper, (r.flags & unicode::ext_upper) != 0);
}

void append_title(std::string& out, char32_t c)
{
    const Record& r = unicode::record(c);
    append_mapping(out, c, r.title, (r.flags & unicode::ext_title) != 0);
}

void append_fold(std::string& out, char32_t c)
{
    const Record& r = unicode::record(c);
    append_mapping(out, c, r.fold, (r.flags & unicode::ext_fold) != 0);
}

// Whether the capital sigma between bytes `start` and `next` of t is final (CPython's
// handle_capital_sigma): the nearest code point before it that is not case-ignorable is cased,
// and the nearest after it that is not case-ignorable is not cased, or there is none.
bool final_sigma(std::string_view t, std::size_t start, std::size_t next)
{
    bool before = false;
    for (std::size_t j = start; j > 0;) {
        j = back(t, j);
        std::size_t at = j;
        const char32_t c = decode(t, at);
        if (!is_case_ignorable(c)) {
            before = is_cased(c);
            break;
        }
    }
    if (!before)
        return false;
    for (std::size_t at = next; at < t.size();) {
        const char32_t c = decode(t, at);
        if (!is_case_ignorable(c))
            return !is_cased(c);
    }
    return true;
}

// lower() of the code point c between bytes `start` and `next` of t (CPython's lower_ucs4).
void append_lower(std::string& out, std::string_view t, std::size_t start, std::size_t next, char32_t c)
{
    if (c == 0x3A3) {   // capital sigma: final or not
        encode(final_sigma(t, start, next) ? 0x3C2 : 0x3C3, out);
        return;
    }
    const Record& r = unicode::record(c);
    append_mapping(out, c, r.lower, (r.flags & unicode::ext_lower) != 0);
}

// Each code point of t through `each(out, start, next, c)`.
template <class Each>
str mapped(std::string_view t, Each each)
{
    std::string out;
    out.reserve(t.size());
    for (std::size_t at = 0; at < t.size();) {
        const std::size_t start = at;
        const char32_t c = decode(t, at);
        each(out, start, at, c);
    }
    return str(std::move(out));
}

template <class Byte>
str mapped_ascii(std::string_view t, Byte byte)
{
    std::string out(t);
    for (std::size_t i = 0; i < out.size(); ++i)
        out[i] = byte(i, out[i]);
    return str(std::move(out));
}

}  // namespace

str str::upper() const
{
    const std::string_view t = view();
    if (all_ascii())
        return mapped_ascii(t, [](std::size_t, char c) { return to_upper(c); });
    return mapped(t, [](std::string& out, std::size_t, std::size_t, char32_t c) { append_upper(out, c); });
}

str str::lower() const
{
    const std::string_view t = view();
    if (all_ascii())
        return mapped_ascii(t, [](std::size_t, char c) { return to_lower(c); });
    return mapped(t, [t](std::string& out, std::size_t start, std::size_t next, char32_t c) {
        append_lower(out, t, start, next, c);
    });
}

str str::casefold() const
{
    const std::string_view t = view();
    if (all_ascii())
        return mapped_ascii(t, [](std::size_t, char c) { return to_lower(c); });
    return mapped(t, [](std::string& out, std::size_t, std::size_t, char32_t c) { append_fold(out, c); });
}

// the first code point in title case, the rest lowered (CPython 3.8 and later)
str str::capitalize() const
{
    const std::string_view t = view();
    if (all_ascii())
        return mapped_ascii(t, [](std::size_t i, char c) { return i == 0 ? to_upper(c) : to_lower(c); });
    return mapped(t, [t](std::string& out, std::size_t start, std::size_t next, char32_t c) {
        if (start == 0)
            append_title(out, c);
        else
            append_lower(out, t, start, next, c);
    });
}

// title case after an uncased code point, lowered after a cased one
str str::title() const
{
    const std::string_view t = view();
    bool previous_cased = false;
    if (all_ascii()) {
        return mapped_ascii(t, [&previous_cased](std::size_t, char c) {
            const bool was = previous_cased;
            previous_cased = ascii_lower(c) || ascii_upper(c);
            return was ? to_lower(c) : to_upper(c);
        });
    }
    return mapped(t, [t, &previous_cased](std::string& out, std::size_t start, std::size_t next, char32_t c) {
        if (previous_cased)
            append_lower(out, t, start, next, c);
        else
            append_title(out, c);
        previous_cased = is_cased(c);
    });
}

// uppercase code points lowered, lowercase ones uppercased, the others (titlecase too) kept
str str::swapcase() const
{
    const std::string_view t = view();
    if (all_ascii())
        return mapped_ascii(t, [](std::size_t, char c) { return ascii_lower(c) ? to_upper(c) : to_lower(c); });
    return mapped(t, [t](std::string& out, std::size_t start, std::size_t next, char32_t c) {
        const std::uint16_t flags = unicode::record(c).flags;
        if (flags & unicode::upper)
            append_lower(out, t, start, next, c);
        else if (flags & unicode::lower)
            append_upper(out, c);
        else
            encode(c, out);
    });
}

bool str::all_have(std::uint16_t properties) const
{
    const std::string_view t = view();
    if (t.empty())
        return false;
    for (std::size_t at = 0; at < t.size();)
        if ((unicode::record(decode(t, at)).flags & properties) == 0)
            return false;
    return true;
}

bool str::isdigit_() const { return all_have(unicode::digit); }
bool str::isdecimal_() const { return all_have(unicode::decimal); }
bool str::isnumeric_() const { return all_have(unicode::numeric); }
bool str::isalpha_() const { return all_have(unicode::alpha); }
bool str::isalnum_() const { return all_have(unicode::alpha | unicode::decimal | unicode::digit | unicode::numeric); }
bool str::isprintable_() const { return view().empty() || all_have(unicode::printable); }

// at least one code point with the `cased` property, and none with an `other` one
bool str::cased_as(std::uint16_t cased, std::uint16_t other) const
{
    const std::string_view t = view();
    bool any = false;
    for (std::size_t at = 0; at < t.size();) {
        const std::uint16_t flags = unicode::record(decode(t, at)).flags;
        if (flags & other)
            return false;
        any = any || (flags & cased) != 0;
    }
    return any;
}

bool str::isupper_() const { return cased_as(unicode::upper, unicode::lower | unicode::title); }
bool str::islower_() const { return cased_as(unicode::lower, unicode::upper | unicode::title); }

// uppercase and titlecase code points only after uncased ones, lowercase only after cased ones
bool str::istitle_() const
{
    const std::string_view t = view();
    bool any = false, previous_cased = false;
    for (std::size_t at = 0; at < t.size();) {
        const std::uint16_t flags = unicode::record(decode(t, at)).flags;
        if (flags & (unicode::upper | unicode::title)) {
            if (previous_cased)
                return false;
            previous_cased = any = true;
        } else if (flags & unicode::lower) {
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
bool str::isidentifier_() const
{
    const std::string_view t = view();
    if (t.empty())
        return false;
    for (std::size_t at = 0; at < t.size();) {
        const bool first = at == 0;
        const std::uint16_t flags = unicode::record(decode(t, at)).flags;
        if ((flags & (first ? unicode::xid_start : unicode::xid_continue)) == 0)
            return false;
    }
    return true;
}

bool str::isspace_() const
{
    const std::string_view t = view();
    if (t.empty())
        return false;
    for (std::size_t at = 0; at < t.size();)
        if (!is_space(decode(t, at)))
            return false;
    return true;
}

bool str::isascii_() const
{
    for (const char b : view())
        if (static_cast<unsigned char>(b) >= 0x80)
            return false;
    return true;
}

// left and right padding to a width in code points; CPython's center puts the odd one on the
// left when the width is odd
str str::padded(Int width, const char* fill, char how) const
{
    const std::int64_t total = width.value() - size().value();
    if (total <= 0)
        return *this;
    std::int64_t left = 0;
    if (how == '>')
        left = total;
    else if (how == '^')
        left = total / 2 + (total & width.value() & 1);
    return str(repeated(fill, left) + text() + repeated(fill, total - left));
}

// zeros after a leading sign
str str::zfill(Int width) const
{
    const std::string& t = text();
    const std::int64_t total = width.value() - size().value();
    if (total <= 0)
        return *this;
    const bool sign = !t.empty() && (t[0] == '+' || t[0] == '-');
    return str((sign ? t.substr(0, 1) : std::string()) + std::string(static_cast<std::size_t>(total), '0') + t.substr(sign ? 1 : 0));
}

Int str::rfind(const str& part) const
{
    const auto at = view().rfind(part.view());
    return at == std::string_view::npos ? -1 : code_points(view().substr(0, at));
}

list<str> str::chars() const
{
    list<str> out;
    const std::string_view t = view();
    for (std::size_t at = 0; at < t.size();) {
        const std::size_t start = at;
        decode(t, at);
        out.append(str(std::string(t.substr(start, at - start))));
    }
    return out;
}

// -- format specs -------------------------------------------------------------------------

namespace {

struct Spec {
    std::string fill = " ";
    char align = 0;
    char sign = '-';
    bool alt = false;
    bool zero = false;
    std::int64_t width = -1;
    char group = 0;
    std::int64_t precision = -1;
    char type = 0;
};

Spec parse_spec(std::string_view s)
{
    Spec p;
    std::size_t i = 0;
    auto is_align = [](char c) { return c == '<' || c == '>' || c == '=' || c == '^'; };
    if (!s.empty()) {
        std::size_t after = 0;
        decode(s, after);   // the fill may be any character
        if (after < s.size() && is_align(s[after])) {
            p.fill = std::string(s.substr(0, after));
            p.align = s[after];
            i = after + 1;
        } else if (is_align(s[0])) {
            p.align = s[0];
            i = 1;
        }
    }
    if (i < s.size() && (s[i] == '+' || s[i] == '-' || s[i] == ' '))
        p.sign = s[i++];
    if (i < s.size() && s[i] == '#') {
        p.alt = true;
        ++i;
    }
    if (i < s.size() && s[i] == '0') {
        p.zero = true;
        ++i;
    }
    if (i < s.size() && ascii_digit(s[i])) {
        p.width = 0;
        while (i < s.size() && ascii_digit(s[i]))
            p.width = p.width * 10 + (s[i++] - '0');
    }
    if (i < s.size() && (s[i] == ',' || s[i] == '_'))
        p.group = s[i++];
    if (i < s.size() && s[i] == '.') {
        ++i;
        p.precision = 0;
        while (i < s.size() && ascii_digit(s[i]))
            p.precision = p.precision * 10 + (s[i++] - '0');
    }
    if (i < s.size())
        p.type = s[i];
    if (p.zero && p.align == 0) {   // 0 before the width: zeros after the sign
        p.fill = "0";
        p.align = '=';
    }
    return p;
}

// separators every `size` digits of an integer part, from the right
std::string grouped(const std::string& digits, char sep, int size)
{
    std::string out;
    const auto n = static_cast<std::int64_t>(digits.size());
    for (std::int64_t i = 0; i < n; ++i) {
        if (i > 0 && (n - i) % size == 0)
            out += sep;
        out += digits[static_cast<std::size_t>(i)];
    }
    return out;
}

// the sign (and prefix) and the body, padded to the width as the spec says
std::string padded(const Spec& p, const std::string& sign, const std::string& body, char default_align)
{
    const std::int64_t n = code_points(sign) + code_points(body);
    const std::int64_t total = p.width - n;
    if (total <= 0)
        return sign + body;
    const char align = p.align ? p.align : default_align;
    switch (align) {
    case '<':
        return sign + body + repeated(p.fill, total);
    case '^':
        return repeated(p.fill, total / 2) + sign + body + repeated(p.fill, total - total / 2);
    case '=':
        return sign + repeated(p.fill, total) + body;
    default:
        return repeated(p.fill, total) + sign + body;
    }
}

std::string sign_of(const Spec& p, bool negative)
{
    if (negative)
        return "-";
    return p.sign == '+' ? "+" : (p.sign == ' ' ? " " : "");
}

}  // namespace

str format_float(double v, const char* spec_text)
{
    const Spec p = parse_spec(spec_text);
    const bool negative = std::signbit(v) && !std::isnan(v);
    double a = std::fabs(v);
    std::string body;
    const bool upper = p.type == 'E' || p.type == 'F' || p.type == 'G';
    char buf[512];
    auto chars = [&](std::chars_format f, int precision) {
        auto r = std::to_chars(buf, buf + sizeof buf, a, f, precision);
        return std::string(buf, r.ptr);
    };
    if (std::isnan(a) || std::isinf(a)) {
        body = std::isnan(a) ? "nan" : "inf";
        if (p.type == '%')
            body += "%";
    } else {
        switch (p.type) {
        case 'f':
        case 'F':
            body = chars(std::chars_format::fixed, static_cast<int>(p.precision < 0 ? 6 : p.precision));
            break;
        case 'e':
        case 'E':
            body = chars(std::chars_format::scientific, static_cast<int>(p.precision < 0 ? 6 : p.precision));
            break;
        case '%':
            a *= 100.0;
            body = chars(std::chars_format::fixed, static_cast<int>(p.precision < 0 ? 6 : p.precision)) + "%";
            break;
        case 'g':
        case 'G':
        case 'n': {
            const int prec = static_cast<int>(p.precision < 0 ? 6 : (p.precision == 0 ? 1 : p.precision));
            body = chars(std::chars_format::general, prec);
            break;
        }
        default:
            if (p.precision < 0) {   // as str() writes it
                body = to_text(a);
            } else {   // like g, with at least one digit after the point when not in e notation
                body = chars(std::chars_format::general, static_cast<int>(p.precision == 0 ? 1 : p.precision));
                if (body.find_first_of(".e") == std::string::npos)
                    body += ".0";
            }
        }
    }
    if (upper)
        for (char& c : body)
            c = to_upper(c);
    if (p.group && !std::isnan(a) && !std::isinf(a)) {   // the integer part's digits
        const std::size_t end = body.find_first_of(".eE%");
        const std::string digits = body.substr(0, end);
        body = grouped(digits, p.group, 3) + (end == std::string::npos ? "" : body.substr(end));
    }
    return str(padded(p, sign_of(p, negative), body, '>'));
}

str format_int(Int v, const char* spec_text)
{
    const Spec p = parse_spec(spec_text);
    switch (p.type) {
    case 'e': case 'E': case 'f': case 'F': case 'g': case 'G': case '%':
        return format_float(static_cast<double>(v.value()), spec_text);   // CPython takes float(v)
    case 'c':
        return str(padded(p, "", chr_unchecked(v.value()).text(), '>'));
    default:
        break;
    }
    const bool negative = v.value() < 0;
    std::uint64_t m = negative ? std::uint64_t(0) - static_cast<std::uint64_t>(v.value()) : static_cast<std::uint64_t>(v.value());
    const int base = p.type == 'x' || p.type == 'X' ? 16 : p.type == 'o' ? 8 : p.type == 'b' ? 2 : 10;
    std::string digits;
    do {
        const int d = static_cast<int>(m % static_cast<std::uint64_t>(base));
        digits.insert(digits.begin(), static_cast<char>(d < 10 ? '0' + d : (p.type == 'X' ? 'A' : 'a') + d - 10));
        m /= static_cast<std::uint64_t>(base);
    } while (m != 0);
    if (p.group)
        digits = grouped(digits, p.group, base == 10 ? 3 : 4);
    std::string prefix;
    if (p.alt && base != 10)
        prefix = std::string("0") + (p.type == 'X' ? 'X' : p.type);
    return str(padded(p, sign_of(p, negative) + prefix, digits, '>'));
}

str format_str(const str& s, const char* spec_text)
{
    const Spec p = parse_spec(spec_text);
    const str body = p.precision >= 0 ? s.slice(0, p.precision) : s;
    return str(padded(p, "", body.text(), '<'));
}

str format_bool(bool v, const char* spec_text)
{
    return format_int(v ? 1 : 0, spec_text);
}

namespace detail {

std::int32_t single_code_point(const str& s)
{
    if (s.size().value() != 1)
        return -1;
    std::size_t at = 0;
    return static_cast<std::int32_t>(decode(s.view(), at));
}

int parse_int(std::string_view text, std::int64_t& out)
{
    const std::string_view t = strip_view(text, true, true, is_space);
    std::size_t at = 0;
    bool negative = false;
    if (at < t.size() && (t[at] == '+' || t[at] == '-'))
        negative = t[at++] == '-';
    if (at == t.size())
        return 1;
    // the magnitude, up to 2**63 (the most negative value)
    const std::uint64_t limit = negative ? 9223372036854775808ULL : 9223372036854775807ULL;
    std::uint64_t magnitude = 0;
    bool overflow = false;
    for (std::size_t i = at; i < t.size(); ++i) {
        const char c = t[i];
        if (c == '_') {   // only between two digits, as in a literal
            if (i == at || i + 1 == t.size() || t[i + 1] < '0' || t[i + 1] > '9' || t[i - 1] < '0' || t[i - 1] > '9')
                return 1;
            continue;
        }
        if (c < '0' || c > '9')
            return 1;
        const auto digit = static_cast<std::uint64_t>(c - '0');
        if (magnitude > (limit - digit) / 10)
            overflow = true;   // keeps reading: a later bad character is still a ValueError
        else
            magnitude = magnitude * 10 + digit;
    }
    if (overflow)
        return 2;
    out = negative ? static_cast<std::int64_t>(0 - magnitude) : static_cast<std::int64_t>(magnitude);
    return 0;
}

bool parse_float(std::string_view text, double& out)
{
    const std::string_view t = strip_view(text, true, true, is_space);
    std::size_t at = 0;
    bool negative = false;
    if (at < t.size() && (t[at] == '+' || t[at] == '-'))
        negative = t[at++] == '-';
    std::string body;
    for (std::size_t i = at; i < t.size(); ++i) {
        const char c = t[i];
        if (c == '_') {   // only between two digits, as in a literal
            const bool digits = i > at && i + 1 < t.size() && t[i - 1] >= '0' && t[i - 1] <= '9' &&
                                t[i + 1] >= '0' && t[i + 1] <= '9';
            if (!digits)
                return false;
            continue;
        }
        body += (c >= 'A' && c <= 'Z') ? static_cast<char>(c - 'A' + 'a') : c;
    }
    double value = 0.0;
    if (body == "inf" || body == "infinity") {
        value = HUGE_VAL;
    } else if (body == "nan") {
        value = NAN;
    } else {
        // digits [. digits] [e [sign] digits], with a digit before or after the point;
        // then strtod, which rounds correctly (and gives inf or 0 past the range).
        const auto digits = [&](std::size_t& i) {
            const std::size_t from = i;
            while (i < body.size() && body[i] >= '0' && body[i] <= '9')
                ++i;
            return i > from;
        };
        std::size_t i = 0;
        bool mantissa = digits(i);
        if (i < body.size() && body[i] == '.') {
            ++i;
            mantissa = digits(i) || mantissa;
        }
        if (!mantissa)
            return false;
        if (i < body.size() && body[i] == 'e') {
            ++i;
            if (i < body.size() && (body[i] == '+' || body[i] == '-'))
                ++i;
            if (!digits(i))
                return false;
        }
        if (i != body.size())
            return false;
        value = std::strtod(body.c_str(), nullptr);
    }
    out = negative ? -value : value;
    return true;
}

}  // namespace detail

}  // namespace snakehead
