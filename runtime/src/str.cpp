// SPDX-License-Identifier: MIT AND PSF-2.0
// Snakehead runtime, str: construction, the methods, repr(), float().
//
// Adapted from CPython 3.14:
// - grouped() (format()'s thousands separators) from Objects/unicodeobject.c's
//   _PyUnicode_InsertThousandsGrouping: one fixed group size and a one-byte separator, built
//   into a std::string from the right and reversed, with no separate counting pass;
// - adjust() from its ADJUST_INDICES macro: a function over 64-bit ints and optional bounds;
// - final_sigma() and append_lower() from its handle_capital_sigma and lower_ucs4: over UTF-8
//   bytes instead of code point indexes, with our own tables (unicode_data.cpp);
// - the full case mappings' packing (`length << 24 | offset` into `special`, the ext_* flags)
//   from Objects/unicodectype.c (EXTENDED_CASE_MASK and the >> 24 length): our own records;
// - g_form()'s choice of exponent notation (decpt <= -4 or decpt > precision, one less with
//   no type) from Python/pystrtod.c's format_float_short: digits from std::to_chars.
// Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Copyright (c) Corporation
// for National Research Initiatives (unicodeobject.c and unicodectype.c say so). Used under the
// PSF License Agreement, with the rest of CPython's LICENSE (snakehead/runtime/LICENSE-CPYTHON).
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
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <algorithm>
#include <array>
#include <atomic>
#include <charconv>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <bit>
#include <cstring>
#include <limits>
#include <memory>
#include <mutex>
#include <string>
#include <string_view>
#include <utility>
#include <vector>
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/os.hpp"
#include "snakehead/str.hpp"
#include "snakehead/bigint.hpp"
#include "snakehead/re.hpp"
#endif
#include "float_text.hpp"
#include "unicode_data.hpp"

namespace snakehead {

const GcType StrObject::gc_type = heap_type<StrObject>();
const Descriptor StrObject::descriptor{"str", nullptr, &StrObject::gc_type, "builtins", type_id("builtins", "str"),
                                       Kind::Str, 0, object_offset_of<StrObject>};

str type_attr_name(const Descriptor* d) { return str(type_short_name(d)); }

str type_attr_module(const Descriptor* d) { return str(d->module != nullptr ? d->module : "builtins"); }

const Descriptor* type_form(const str& text)
{
    struct Form {
        std::string text;
        Descriptor desc{};
    };
    static std::vector<std::unique_ptr<Form>> made;
    static snakehead::os::mutex making;   // (a job's thread asks too)
    const std::lock_guard<snakehead::os::mutex> hold(making);
    for (const auto& f : made)
        if (f->text == text.view())
            return &f->desc;
    auto f = std::make_unique<Form>();
    f->text = std::string(text.view());
    f->desc = Descriptor{f->text.c_str(), nullptr, nullptr, "typing", 0, Kind::Type, DescFlags::type_form};
    made.push_back(std::move(f));
    return &made.back()->desc;
}

str type_repr(const Descriptor* d)
{
    if ((d->flags & DescFlags::type_form) != 0)   // list[int], int | None: as written
        return str(std::string_view(d->name));
    const bool enum_ = d->kind == Kind::Enum;
    std::string out = enum_ ? "<enum '" : "<class '";
    if (d->module != nullptr && std::strcmp(d->module, "builtins") != 0 && !enum_) {
        out += d->module;
        out += '.';
    }
    out += type_short_name(d);
    out += "'>";
    return str(std::move(out));
}

namespace {

bool continuation(char b) { return (static_cast<unsigned char>(b) & 0xC0) == 0x80; }

std::int64_t code_points(std::string_view t)
{
    std::int64_t n = static_cast<std::int64_t>(t.size());
    std::size_t i = 0;
    for (; i + 8 <= t.size(); i += 8) {
        std::uint64_t w;
        std::memcpy(&w, t.data() + i, 8);
        n -= std::popcount((w >> 7) & (~w >> 6) & 0x0101010101010101u);
    }
    for (; i < t.size(); ++i)
        n -= continuation(t[i]) ? 1 : 0;
    return n;
}

// How many of the 8 bytes at p start a code point.
int leads(const char* p)
{
    std::uint64_t w;
    std::memcpy(&w, p, 8);
    return 8 - std::popcount((w >> 7) & (~w >> 6) & 0x0101010101010101u);
}

// The byte offset n code points after byte `at`, where one starts.
std::size_t forward(std::string_view t, std::size_t at, std::int64_t n)
{
    for (int c; at + 8 <= t.size() && (c = leads(t.data() + at)) <= n; at += 8)
        n -= c;
    for (; at < t.size(); ++at)
        if (!continuation(t[at]) && n-- == 0)
            break;
    return at;
}

// The byte offset n code points before the end.
std::size_t backward(std::string_view t, std::int64_t n)
{
    std::size_t at = t.size();
    for (int c; at >= 8 && (c = leads(t.data() + at - 8)) < n; at -= 8)
        n -= c;
    while (n > 0)
        n -= continuation(t[--at]) ? 0 : 1;
    return at;
}

constexpr std::int64_t index_step = StrObject::index_step;

// Where an indexed str's offsets start after its header, for a text of `size` bytes.
constexpr std::size_t index_at(std::size_t size) { return (size + 1 + 3) & ~std::size_t{3}; }

// Whether a text of these measures is indexed.
constexpr bool wants_index(std::size_t size, std::int64_t length)
{
    return length != static_cast<std::int64_t>(size) && length >= 2 * index_step && size <= UINT32_MAX;
}

// An offset of the index, which other threads may read and write too.
#if defined(__cpp_lib_atomic_ref)
inline std::atomic_ref<std::uint32_t> index_entry(std::uint32_t& entry) { return std::atomic_ref<std::uint32_t>(entry); }
#else   // (a standard library without std::atomic_ref: read as the atomic it is laid out as)
static_assert(sizeof(std::atomic<std::uint32_t>) == sizeof(std::uint32_t) &&
              alignof(std::atomic<std::uint32_t>) == alignof(std::uint32_t));
inline std::atomic<std::uint32_t>& index_entry(std::uint32_t& entry)
{
    return reinterpret_cast<std::atomic<std::uint32_t>&>(entry);
}
#endif

// The byte offset of code point k * index_step (k >= 1) of an indexed str, counted on from the
// last offset known before it where it is not known yet. Another thread may do the same: each
// writes the same numbers.
std::size_t indexed_offset(StrObject* o, std::int64_t k)
{
    auto* const index = reinterpret_cast<std::uint32_t*>(o->data() + index_at(o->size)) - 1;
    const auto known = [index](std::int64_t j) {
        return index_entry(index[j]).load(std::memory_order_relaxed);
    };
    if (const std::uint32_t at = known(k); at != 0)
        return at;
    std::int64_t j = k - 1;
    while (j > 0 && known(j) == 0)
        --j;
    std::size_t at = j > 0 ? known(j) : 0;
    const std::string_view t(o->data(), o->size);
    while (j < k) {
        at = forward(t, at, index_step);
        index_entry(index[++j]).store(static_cast<std::uint32_t>(at), std::memory_order_relaxed);
    }
    return at;
}

// The byte offset of code point i, 0 <= i <= length.
std::size_t offset_of(const str& s, std::int64_t i)
{
    StrObject* const o = s.object();
    if (o == nullptr)
        return 0;
    if (o->length == static_cast<std::int64_t>(o->size))   // all ASCII
        return static_cast<std::size_t>(i);
    const std::string_view t(o->data(), o->size);
    if (o->length - i <= index_step || (!o->indexed && i > o->length / 2))
        return backward(t, o->length - i);
    if (o->indexed && i >= index_step)
        return forward(t, indexed_offset(o, i / index_step), i % index_step);
    return forward(t, 0, i);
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

// The whitespace int() and float() take around a number: str.isspace()'s but for U+001C to U+001F,
// which CPython's conversion leaves in the text (Py_ISSPACE is asked of what is ASCII).
bool is_number_space(char32_t c) { return is_space(c) && !(c >= 0x1C && c <= 0x1F); }

// Code points that repr() escapes (see str.hpp): those str.isprintable() rejects.
bool escaped_in_repr(char32_t c)
{
#if defined(SNAKEHEAD_MCU)   // (without record()'s tables, 33 KB)
    return !unicode::is_printable(c);
#else
    return (unicode::record(c).flags & unicode::printable) == 0;
#endif
}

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

#if defined(SNAKEHEAD_GC_MINI)
str str::of_literal(const char* text, std::size_t) { return str(std::string_view(text)); }
#else
namespace {
// The program's literals, each made once, for good: a table by the address of the literal's array. A
// loop that stores one makes nothing, which the compiler counts on (Shadow.allocates_any). An entry is never
// taken out; where a literal finds no place near its own (a program of thousands of them), it is made each time.
struct Literal {
    const char* address;
    StrObject o;   // (its text follows)
};
constexpr std::size_t literal_slots = 8192, literal_near = 64;
constinit std::atomic<Literal*> literals[literal_slots] = {};
}  // namespace

str str::of_literal(const char* text, std::size_t n)
{
    if (n < 2)
        return str(std::string_view(text));   // (one ASCII character, or none, is static already)
    const auto address = static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(text));
    const auto first = static_cast<std::size_t>((address * 0x9E3779B97F4A7C15u) >> 51);
    for (std::size_t k = 0; k < literal_near; ++k) {
        std::atomic<Literal*>& slot = literals[(first + k) % literal_slots];
        Literal* l = slot.load(std::memory_order_acquire);
        if (l == nullptr) {
            const std::string_view t(text);
            if (t.size() != n)
                break;
            void* const cell = std::malloc(sizeof(Literal) + n + 1);
            if (cell == nullptr)
                break;
            Literal* const made = ::new (cell) Literal{text, StrObject(&StrObject::gc_type, n)};
            made->o.length = code_points(t);
            std::memcpy(made->o.data(), text, n + 1);
            if (slot.compare_exchange_strong(l, made, std::memory_order_acq_rel, std::memory_order_acquire))
                return of_object(&made->o);
            std::free(cell);   // another thread's is there now
        }
        if (l->address != text)
            continue;
        if (l->o.size == n && std::memcmp(l->o.data(), text, n + 1) == 0)
            return of_object(&l->o);
        break;   // (an array that has changed: no literal)
    }
    return str(std::string_view(text));
}
#endif

namespace {

// The strs of one ASCII character, and the empty one, in static storage: made once, whatever
// makes them (s[i], for c in s, chr(), a literal).
struct Ascii {
    StrObject o;
    char text[8];
};
template <std::size_t... I>
constexpr std::array<Ascii, sizeof...(I)> ascii_strs(std::index_sequence<I...>)
{
    return {{{StrObject(&StrObject::gc_type, 1), {static_cast<char>(I)}}...}};
}
constinit const std::array<Ascii, 128> ascii = ascii_strs(std::make_index_sequence<128>());
constinit const Ascii empty = {StrObject(&StrObject::gc_type, 0), {}};
static_assert(sizeof(Ascii) == sizeof(StrObject) + 8);   // the text right after the header

// The bytes of a str's cell.
std::size_t cell_bytes(std::size_t size, std::int64_t length)
{
    return sizeof(StrObject) + (wants_index(size, length)
                                    ? index_at(size) + static_cast<std::size_t>(length / index_step) * sizeof(std::uint32_t)
                                    : size + 1);
}

// A new str object in a cell of `bytes`, its text not written: the cell is zeroed, so the NUL
// and the unknown offsets are there.
StrObject* blank(std::size_t bytes, std::size_t size, std::int64_t length)
{
    void* p = allocate(bytes);
    Object* typed = detail::typed_cell<StrObject>(p);
    detail::adopt(p, typed);
    auto* o = detail::construct_typed<StrObject>(p);
    o->size = size;
    o->length = length;
    return o;
}

StrObject* joined(const str& a, const str& b)
{
    const std::string_view x = a.view(), y = b.view();
    const std::size_t size = x.size() + y.size();
    const std::int64_t length = a.size().value() + b.size().value();
    StrObject* const o = blank(cell_bytes(size, length), size, length);
    o->indexed = wants_index(size, length) ? 1 : 0;
    if (!x.empty())
        std::memcpy(o->data(), x.data(), x.size());
    if (!y.empty())
        std::memcpy(o->data() + x.size(), y.data(), y.size());
    return o;
}

// A str object of the text, `length` code points long: one allocation.
StrObject* new_str(std::string_view text, std::int64_t length)
{
    if (text.size() <= 1) {
        if (text.empty())
            return const_cast<StrObject*>(&empty.o);
        if (static_cast<unsigned char>(text[0]) < 0x80)
            return const_cast<StrObject*>(&ascii[static_cast<unsigned char>(text[0])].o);
    }
    StrObject* const o = blank(cell_bytes(text.size(), length), text.size(), length);
    o->indexed = wants_index(text.size(), length) ? 1 : 0;
    std::memcpy(o->data(), text.data(), text.size());
    return o;
}
StrObject* new_str(std::string_view text) { return new_str(text, code_points(text)); }

// A str of a part of `whole`, whose code points need no count where `whole` is all ASCII.
str part_of(const str& whole, std::string_view text)
{
    const StrObject* const o = whole.object();
    const bool ascii_only = o == nullptr || o->length == static_cast<std::int64_t>(o->size);
    return str::of_object(new_str(text, ascii_only ? static_cast<std::int64_t>(text.size()) : code_points(text)));
}

// Copies n bytes; a short text (most pieces of a join or a split) without a call.
inline void copy_text(char* to, const char* from, std::size_t n)
{
    if (n > 16) {
        std::memcpy(to, from, n);
    } else if (n >= 8) {   // (the two halves overlap)
        std::uint64_t a, b;
        std::memcpy(&a, from, 8);
        std::memcpy(&b, from + n - 8, 8);
        std::memcpy(to, &a, 8);
        std::memcpy(to + n - 8, &b, 8);
    } else if (n >= 4) {
        std::uint32_t a, b;
        std::memcpy(&a, from, 4);
        std::memcpy(&b, from + n - 4, 4);
        std::memcpy(to, &a, 4);
        std::memcpy(to + n - 4, &b, 4);
    } else if (n > 0) {
        to[0] = from[0];
        to[n / 2] = from[n / 2];
        to[n - 1] = from[n - 1];
    }
}

std::size_t search(std::string_view t, std::string_view s, bool last = false);
std::size_t search_from(std::string_view t, std::string_view s, std::size_t from);

// The next place of s in t from `from`: of one byte (a separator, mostly) by a look at the first
// few bytes before memchr is called.
inline std::size_t find_next(std::string_view t, std::string_view s, std::size_t from)
{
    if (s.size() != 1)
        return search_from(t, s, from);
    const char c = s[0];
    for (const std::size_t close = (std::min)(t.size(), from + 12); from < close; ++from)
        if (t[from] == c)
            return from;
    return t.find(c, from);
}

// `whole` with `replacement` in the place of `old` (not empty), at most `count` times. Always an
// object of its own, not `whole`: compiled code may grow `whole` in place later (own::append).
str replaced(const str& whole, const str& old, const str& replacement, std::int64_t count)
{
    const std::string_view t = whole.view(), o = old.view(), r = replacement.view();
    std::size_t at = count > 0 ? find_next(t, o, 0) : std::string_view::npos;
    if (at == std::string_view::npos)
        return str::of_object(new_str(t, whole.size().value()));
    std::size_t first[32];
    std::vector<std::size_t> more;   // the places after the first 32
    std::int64_t n = 0;
    do {
        if (n < 32)
            first[n] = at;
        else
            more.push_back(at);
        ++n;
        at = n < count ? find_next(t, o, at + o.size()) : std::string_view::npos;
    } while (at != std::string_view::npos);
    // (n times old's size is at most t's; only the replacement's can pass what a size holds)
    const auto times = static_cast<std::size_t>(n);
    const std::size_t rest = t.size() - times * o.size();
    if (r.size() != 0 && times > (static_cast<std::size_t>(PTRDIFF_MAX) - rest) / r.size()) {
        detail::request_refused(UINT64_MAX);
    }
    const std::size_t size = rest + times * r.size();
    const std::int64_t length = whole.size().value() + n * (replacement.size().value() - old.size().value());
    if (size <= 1) {   // (an object of static storage)
        std::size_t kept = 0;   // the byte of t that is in no match, where r is empty
        for (std::int64_t k = 0; k < n && kept == (k < 32 ? first[k] : more[static_cast<std::size_t>(k - 32)]); ++k)
            kept += o.size();
        return str::of_object(new_str(size == 0 ? std::string_view() : rest == 0 ? r : t.substr(kept, 1)));
    }
    StrObject* const made = blank(cell_bytes(size, length), size, length);
    made->indexed = wants_index(size, length) ? 1 : 0;
    char* to = made->data();
    std::size_t from = 0;
    for (std::int64_t k = 0; k < n; ++k) {
        const std::size_t place = k < 32 ? first[k] : more[static_cast<std::size_t>(k - 32)];
        copy_text(to, t.data() + from, place - from);
        to += place - from;
        copy_text(to, r.data(), r.size());
        to += r.size();
        from = place + o.size();
    }
    copy_text(to, t.data() + from, t.size() - from);
    return str::of_object(made);
}

}  // namespace

str own::append_pieces(const str& s, std::uint64_t& room, const Piece* pieces, std::size_t n)
{
    std::size_t more = 0;
    std::int64_t longer = 0;
    for (std::size_t k = 0; k < n; ++k) {
        more += pieces[k].text.size();
        longer += pieces[k].length >= 0 ? pieces[k].length : code_points(pieces[k].text);
    }
    if (more == 0)
        return s;
    StrObject* const old = s.object();
    const std::size_t had = old != nullptr ? old->size : 0, size = had + more;
    const bool in_place = size < room;
    StrObject* o = old;
    auto held = static_cast<std::size_t>(room);
    if (!in_place) {
        // room to spare: twice the text where it grew here before (half as much again when it
        // is long), a quarter more where it may not grow again
        held = std::max<std::size_t>(size + (room == 0 ? size / 4 : (size < 65536 ? size : size / 2)) + 1, 40);
        // (with the offsets settle() may leave to it)
        const std::size_t offsets = held / static_cast<std::size_t>(index_step) * sizeof(std::uint32_t) + 3;
        o = blank(sizeof(StrObject) + held + offsets, had, s.size().value());
        if (had != 0)
            std::memcpy(o->data(), old->data(), had);
    }
    char* at = o->data() + had;
    for (std::size_t k = 0; k < n; ++k) {
        if (!pieces[k].text.empty())   // (a piece may be s itself: its bytes are before `at`)
            std::memcpy(at, pieces[k].text.data(), pieces[k].text.size());
        at += pieces[k].text.size();
    }
    o->size = size;
    o->length += longer;
    if (!in_place && room != 0)   // no one else holds the old one
        snakehead::gc::release(old);
    room = held;
    return str::of_object(o);
}

void own::settle(const str& s)
{
    StrObject* const o = s.object();
    o->indexed = wants_index(o->size, o->length) ? 1 : 0;
}

str::str(std::string text) : o_(new_str(text)) {}

str::str(Joined, const str& a, const str& b) : o_(joined(a, b)) {}

str::str(std::string_view text) : o_(new_str(text)) {}

bool text_has_code(std::string_view text, char32_t c)
{
    for (std::size_t at = 0; at < text.size();)
        if (decode(text, at) == c)
            return true;
    return false;
}

std::string str::text() const { return std::string(view()); }

std::string_view str::view() const
{
    return o_ != nullptr ? std::string_view(o_->data(), o_->size) : std::string_view();
}

str str::unchecked(std::int64_t i) const
{
    const std::string_view t = view();
    const std::size_t start = offset_of(*this, i);
    std::size_t end = start + 1;
    while (end < t.size() && continuation(t[end]))
        ++end;
    return of_object(new_str(t.substr(start, end - start), 1));
}

char32_t str::code_past_ascii(std::int64_t i) const
{
    const std::string_view t = view();
    std::size_t at = offset_of(*this, i);
    return decode(t, at);
}

str str::slice(Int start, Int stop) const
{
    const std::int64_t n = size().value();
    const auto clamp = [n](std::int64_t i) {
        if (i < 0)
            i += n;
        return i < 0 ? 0 : (i > n ? n : i);
    };
    const std::int64_t a = clamp(start.clamped()), b = clamp(stop.clamped());
    if (b <= a)
        return str(std::string_view());
    const std::string_view t = view();
    const std::size_t from = offset_of(*this, a);
    return of_object(new_str(t.substr(from, offset_of(*this, b) - from), b - a));
}

str str::slice_stepped(Bound start, Bound stop, Int step) const
{
    const std::int64_t n = size().value();
    const SliceRange r = slice_range(start, stop, step, n);
    const std::string_view t = view();
    if (r.count == 0)
        return str(std::string_view());
    if (r.step == 1) {
        const std::size_t from = offset_of(*this, r.start);
        return of_object(new_str(t.substr(from, offset_of(*this, r.start + r.count) - from), r.count));
    }
    std::string out;
    if (all_ascii()) {
        out.reserve(static_cast<std::size_t>(r.count));
        for (std::int64_t k = 0, i = r.start; k < r.count; ++k, i += r.step)
            out += t[static_cast<std::size_t>(i)];
        return str(std::move(out));
    }
    // where each code point starts, and the end
    std::vector<std::size_t> at;
    at.reserve(static_cast<std::size_t>(n) + 1);
    for (std::size_t b = 0; b < t.size(); ++b)
        if (!continuation(t[b]))
            at.push_back(b);
    at.push_back(t.size());
    for (std::int64_t k = 0, i = r.start; k < r.count; ++k, i += r.step) {
        const auto c = static_cast<std::size_t>(i);
        out.append(t.substr(at[c], at[c + 1] - at[c]));
    }
    return str(std::move(out));
}

namespace {
// Where s is in t (its last place with `last`), as std::string_view finds it, in linear time:
// the plain search takes the product of the two lengths on a text that nearly matches at every
// place ("abcab" * n), so past a budget of compared bytes the search goes on by the needle's
// borders (Knuth, Morris and Pratt).
std::size_t search(std::string_view t, std::string_view s, bool last)
{
    constexpr std::size_t npos = std::string_view::npos;
    const std::size_t n = t.size(), m = s.size();
    if (m > n)
        return npos;
    if (m < 32 || n - m < 64)
        return last ? t.rfind(s) : t.find(s);
    // (from the end, both are read backwards)
    auto at_t = [&](std::size_t i) { return last ? t[n - 1 - i] : t[i]; };
    auto at_s = [&](std::size_t i) { return last ? s[m - 1 - i] : s[i]; };
    std::size_t budget = 8 * n + 256, i = 0;
    for (; i <= n - m && budget != 0; i++) {
        if (!last) {
            const void* p = std::memchr(t.data() + i, s[0], n - m - i + 1);
            if (p == nullptr)
                return npos;
            i = static_cast<std::size_t>(static_cast<const char*>(p) - t.data());
        }
        std::size_t k = 0;
        while (k < m && at_t(i + k) == at_s(k))
            k++;
        if (k == m)
            return last ? n - m - i : i;
        budget -= std::min(budget, k + 1);
    }
    if (i > n - m)
        return npos;
    std::vector<std::size_t> border(m, 0);   // of each prefix, its longest border
    for (std::size_t j = 1, k = 0; j < m; j++) {
        while (k > 0 && at_s(j) != at_s(k))
            k = border[k - 1];
        if (at_s(j) == at_s(k))
            k++;
        border[j] = k;
    }
    for (std::size_t k = 0; i < n; i++) {
        while (k > 0 && at_t(i) != at_s(k))
            k = border[k - 1];
        if (at_t(i) == at_s(k))
            k++;
        if (k == m)
            return last ? n - 1 - i : i + 1 - m;
    }
    return npos;
}
// the same from a place on
std::size_t search_from(std::string_view t, std::string_view s, std::size_t from)
{
    const std::size_t at = search(t.substr(from), s);
    return at == std::string_view::npos ? at : from + at;
}
}  // namespace

bool str::contains(const str& part) const { return search(view(), part.view()) != std::string_view::npos; }
bool str::startswith(const str& prefix) const { return view().starts_with(prefix.view()); }
bool str::endswith(const str& suffix) const { return view().ends_with(suffix.view()); }

Int str::find(const str& part) const
{
    const std::size_t at = search(view(), part.view());
    return at == std::string_view::npos ? -1 : code_points(view().substr(0, at));
}

Int str::count(const str& part) const
{
    const std::string_view t = view(), p = part.view();
    if (p.empty())
        return size().value() + 1;
    std::int64_t n = 0;
    for (std::size_t at = search(t, p); at != std::string_view::npos; at = search_from(t, p, at + p.size()))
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
    return replaced(*this, old, replacement, INT64_MAX);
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
        out.append(part_of(*this, t.substr(start, end - start)));
        at = end;
    }
    return out;
}

list<str> str::split_on(const str& separator) const
{
    const std::string_view t = view(), s = separator.view();
    list<str> out;
    std::size_t from = 0;
    for (std::size_t at = find_next(t, s, 0); at != std::string_view::npos; at = find_next(t, s, from)) {
        out.append(part_of(*this, t.substr(from, at - from)));
        from = at + s.size();
    }
    out.append(part_of(*this, t.substr(from)));
    return out;
}

str str::join(const list<str>& given) const
{
    const list<str> parts = given.stable();   // (walked twice: the sizes, then the text)
    // (one part may stand in the list many times: the sum can pass what a size holds)
    constexpr auto most = static_cast<std::size_t>(PTRDIFF_MAX);
    std::size_t size = 0;
    std::int64_t length = 0, n = 0;
    for (const str& part : parts) {
        if (part.view().size() > most - size)
            detail::request_refused(UINT64_MAX);
        size += part.view().size();
        length += part.size().value();
        ++n;
    }
    if (n == 0)
        return str(std::string_view());
    const std::string_view between = view();
    if (between.size() != 0 && static_cast<std::size_t>(n - 1) > (most - size) / between.size())
        detail::request_refused(UINT64_MAX);
    size += between.size() * static_cast<std::size_t>(n - 1);
    length += this->size().value() * (n - 1);
    StrObject* const o = blank(cell_bytes(size, length), size, length);
    o->indexed = wants_index(size, length) ? 1 : 0;
    char* at = o->data();
    for (const str& part : parts) {
        const std::string_view t = part.view();
        copy_text(at, t.data(), t.size());
        at += t.size();
        if (--n > 0) {
            copy_text(at, between.data(), between.size());
            at += between.size();
        }
    }
    return of_object(o);
}

str operator+(const str& a, const str& b)
{
    return str(str::Joined{}, a, b);
}

bool detail::repeat_overflows(const str& s, std::int64_t times)
{
    const auto count = static_cast<std::uint64_t>(s.size().value());
    const auto n = static_cast<std::uint64_t>(times);
    if (request_bytes(count, n) > std::uint64_t{INT64_MAX})
        return true;
    // CPython's kind: the widest code point decides the bytes of each (PEP 393)
    std::uint64_t width = 1;
    const std::string_view t = s.view();
    for (std::size_t at = 0; at < t.size();) {
        const char32_t c = decode(t, at);
        if (c > 0xffff)
            width = 4;
        else if (c > 0xff && width < 2)
            width = 2;
    }
    const std::uint64_t cpython = request_bytes(request_bytes(count, n), width);
    if (cpython > max_request)
        return false;
    detail::request_refused(cpython);   // the fatal error: more than the heap can ever hold
}

str repeat(const str& s, std::int64_t times)
{
    std::string out;
    if (times > 0 && !s.view().empty()) {   // ("" * 10**18: no loop)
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

namespace detail {
std::vector<char32_t> code_points_of(const str& s) { return decode_all(s.view()); }
void append_code_point(std::string& out, char32_t c) { encode(c, out); }
}  // namespace detail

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
    return detail::key_mix(detail::key_bits(static_cast<std::int64_t>(h)));
}

// -- ASCII helpers, padding, rfind, chars ---------------------------------------------------

namespace {

bool ascii_lower(char c) { return c >= 'a' && c <= 'z'; }
bool ascii_upper(char c) { return c >= 'A' && c <= 'Z'; }
bool ascii_digit(char c) { return c >= '0' && c <= '9'; }
char to_upper(char c) { return ascii_lower(c) ? static_cast<char>(c - 32) : c; }
char to_lower(char c) { return ascii_upper(c) ? static_cast<char>(c + 32) : c; }

std::string repeated(std::string_view unit, std::int64_t n)
{
    std::string out;
    out.reserve(unit.size() * static_cast<std::size_t>(n > 0 ? n : 0));
    for (std::int64_t k = 0; k < n; ++k)
        out += unit;
    return out;
}

// Room for `total` code points of padding, of at most 4 bytes: past what a str can hold CPython's
// MemoryError or the fatal error (SPEC.md 4.3's memory rule), before any is written
void check_padding(std::int64_t total, std::size_t unit)
{
    const std::uint64_t bytes = request_bytes(unit, static_cast<std::uint64_t>(total));
    if (bytes > detail::max_own_bytes) [[unlikely]]
        check_request(bytes, bytes);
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
str str::padded(Int width, std::string_view fill, char how) const
{
    if (width.value() <= size().value())
        return *this;
    const std::int64_t total = width.value() - size().value();
    check_padding(total, fill.size());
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
    if (width.value() <= size().value())
        return *this;
    const std::int64_t total = width.value() - size().value();
    check_padding(total, 1);
    const std::string& t = text();
    const bool sign = !t.empty() && (t[0] == '+' || t[0] == '-');
    return str((sign ? t.substr(0, 1) : std::string()) + std::string(static_cast<std::size_t>(total), '0') + t.substr(sign ? 1 : 0));
}

Int str::rfind(const str& part) const
{
    const auto at = search(view(), part.view(), true);
    return at == std::string_view::npos ? -1 : code_points(view().substr(0, at));
}

namespace {
// CPython's ADJUST_INDICES: the bounds of s[start:end] in code points (start may be past the end)
void adjust(Bound start, Bound end, std::int64_t n, std::int64_t& a, std::int64_t& b)
{
    a = start.given ? start.value : 0;
    b = end.given ? end.value : n;
    if (b > n)
        b = n;
    else if (b < 0) {
        b += n;
        if (b < 0)
            b = 0;
    }
    if (a < 0) {
        a += n;
        if (a < 0)
            a = 0;
    }
}

bool line_break(char32_t c)
{
    return c == '\n' || c == '\r' || c == 0x0B || c == 0x0C || c == 0x1C || c == 0x1D || c == 0x1E || c == 0x85 ||
           c == 0x2028 || c == 0x2029;
}
}  // namespace

Int str::find(const str& part, Bound start, Bound end) const
{
    const std::int64_t n = size().value();
    std::int64_t a, b;
    adjust(start, end, n, a, b);
    if (a > n || b - a < part.size().value())
        return -1;
    const std::string_view t = view();
    const std::size_t from = offset_of(*this, a), to = offset_of(*this, b);
    const std::size_t at = search(t.substr(from, to - from), part.view());
    return at == std::string_view::npos ? -1 : a + code_points(t.substr(from, at));
}

Int str::rfind(const str& part, Bound start, Bound end) const
{
    const std::int64_t n = size().value();
    std::int64_t a, b;
    adjust(start, end, n, a, b);
    if (a > n || b - a < part.size().value())
        return -1;
    const std::string_view t = view();
    const std::size_t from = offset_of(*this, a), to = offset_of(*this, b);
    const std::size_t at = search(t.substr(from, to - from), part.view(), true);
    return at == std::string_view::npos ? -1 : a + code_points(t.substr(from, at));
}

Int str::count(const str& part, Bound start, Bound end) const
{
    const std::int64_t n = size().value();
    std::int64_t a, b;
    adjust(start, end, n, a, b);
    if (a > n || b < a)
        return 0;
    if (part.view().empty())
        return b - a + 1;
    const std::string_view t = view();
    const std::size_t from = offset_of(*this, a), to = offset_of(*this, b);
    const std::string_view w = t.substr(from, to - from), p = part.view();
    std::int64_t k = 0;
    for (std::size_t at = search(w, p); at != std::string_view::npos; at = search_from(w, p, at + p.size()))
        ++k;
    return k;
}

bool str::startswith(const str& prefix, Bound start, Bound end) const
{
    const std::int64_t n = size().value();
    std::int64_t a, b;
    adjust(start, end, n, a, b);
    if (b - prefix.size().value() < a)
        return false;
    const std::string_view t = view();
    const std::size_t from = offset_of(*this, a), to = offset_of(*this, b);
    return t.substr(from, to - from).starts_with(prefix.view());
}

bool str::endswith(const str& suffix, Bound start, Bound end) const
{
    const std::int64_t n = size().value();
    std::int64_t a, b;
    adjust(start, end, n, a, b);
    if (b - suffix.size().value() < a)
        return false;
    const std::string_view t = view();
    const std::size_t from = offset_of(*this, a), to = offset_of(*this, b);
    return t.substr(from, to - from).ends_with(suffix.view());
}

str str::expandtabs(Int tabsize) const
{
    // CPython's tabsize is a C int
    if (tabsize.clamped() > INT32_MAX || tabsize.clamped() < INT32_MIN) [[unlikely]]
        fault(FaultKind::OverflowError, "Python int too large to convert to C int");
    const std::string_view t = view();
    std::string out;
    std::int64_t column = 0;
    for (std::size_t at = 0; at < t.size();) {
        const std::size_t start = at;
        const char32_t c = decode(t, at);
        if (c == '\t') {
            if (tabsize.value() > 0) {
                const std::int64_t pad = tabsize.value() - column % tabsize.value();
                out.append(static_cast<std::size_t>(pad), ' ');
                column += pad;
            }
        } else {
            out += t.substr(start, at - start);
            column = (c == '\n' || c == '\r') ? 0 : column + 1;
        }
    }
    return str(std::move(out));
}

str str::removeprefix(const str& prefix) const
{
    return view().starts_with(prefix.view()) ? str(view().substr(prefix.view().size())) : *this;
}

str str::removesuffix(const str& suffix) const
{
    return !suffix.view().empty() && view().ends_with(suffix.view()) ? str(view().substr(0, view().size() - suffix.view().size()))
                                                                    : *this;
}

str str::replace(const str& old, const str& replacement, Int count) const
{
    if (count.value() < 0)
        return replace(old, replacement);
    const std::string_view t = view(), o = old.view(), r = replacement.view();
    std::string out;
    std::int64_t left = count.value();
    if (o.empty()) {   // "ab".replace("", "-", 2) is "-a-b"
        std::size_t at = 0;
        while (at < t.size() && left > 0) {
            out += r;
            --left;
            const std::size_t start = at;
            decode(t, at);
            out += t.substr(start, at - start);
        }
        if (at == t.size() && left > 0)
            out += r;
        out += t.substr(at);
        return str(std::move(out));
    }
    return replaced(*this, old, replacement, left);
}

std::tuple<str, str, str> str::partition_on(const str& separator, bool from_right) const
{
    const std::string_view t = view(), s = separator.view();
    const std::size_t at = search(t, s, from_right);
    if (at == std::string_view::npos)
        return from_right ? std::tuple<str, str, str>{str(""), str(""), *this} : std::tuple<str, str, str>{*this, str(""), str("")};
    return {str(t.substr(0, at)), separator, str(t.substr(at + s.size()))};
}

list<str> str::split_at_most(const str& separator, Int maxsplit, bool from_right) const
{
    const std::string_view t = view(), s = separator.view();
    std::int64_t left = maxsplit.value() < 0 ? INT64_MAX : maxsplit.value();
    std::vector<std::string_view> parts;
    if (!from_right) {
        std::size_t from = 0;
        for (std::size_t at = search(t, s); at != std::string_view::npos && left > 0; at = search_from(t, s, from), --left) {
            parts.push_back(t.substr(from, at - from));
            from = at + s.size();
        }
        parts.push_back(t.substr(from));
    } else {
        std::size_t to = t.size();
        while (left > 0 && to >= s.size()) {
            const std::size_t at = search(t.substr(0, to), s, true);
            if (at == std::string_view::npos)
                break;
            parts.push_back(t.substr(at + s.size(), to - at - s.size()));
            to = at;
            --left;
        }
        parts.push_back(t.substr(0, to));
        std::reverse(parts.begin(), parts.end());
    }
    list<str> out;
    for (const auto& p : parts)
        out.append(part_of(*this, p));
    return out;
}

list<str> str::split_whitespace(Int maxsplit, bool from_right) const
{
    const std::string_view t = view();
    std::int64_t left = maxsplit.value() < 0 ? INT64_MAX : maxsplit.value();
    const auto space = [](char32_t c) { return is_space(c); };
    const auto word = [](char32_t c) { return !is_space(c); };
    list<str> out;
    if (!from_right) {
        for (std::string_view rest = strip_view(t, true, false, space); !rest.empty();) {
            // (past maxsplit: the rest, its trailing whitespace kept)
            const std::string_view after = left == 0 ? std::string_view() : strip_view(rest, true, false, word);
            out.append(part_of(*this, rest.substr(0, rest.size() - after.size())));
            rest = strip_view(after, true, false, space);
            --left;
        }
    } else {
        for (std::string_view rest = strip_view(t, false, true, space); !rest.empty();) {
            const std::string_view before = left == 0 ? std::string_view() : strip_view(rest, false, true, word);
            out.append(part_of(*this, rest.substr(before.size())));
            rest = strip_view(before, false, true, space);
            --left;
        }
        out.reverse();
    }
    return out;
}

list<str> str::splitlines(bool keepends) const
{
    const std::string_view t = view();
    list<str> out;
    std::size_t start = 0;
    for (std::size_t at = 0; at < t.size();) {
        const std::size_t here = at;
        const char32_t c = decode(t, at);
        if (!line_break(c))
            continue;
        if (c == '\r' && at < t.size() && t[at] == '\n')
            ++at;   // \r\n is one break
        out.append(str(t.substr(start, (keepends ? at : here) - start)));
        start = at;
    }
    if (start < t.size())
        out.append(str(t.substr(start)));
    return out;
}

list<str> str::chars() const
{
    list<str> out;
    const std::string_view t = view();
    for (std::size_t at = 0; at < t.size();) {
        const std::size_t start = at;
        decode(t, at);
        out.append(of_object(new_str(t.substr(start, at - start), 1)));
    }
    return out;
}

// -- format specs -------------------------------------------------------------------------

namespace {

struct Spec {
    std::string fill = " ";
    char align = 0;
    char sign = '-';
    bool no_neg_0 = false;   // z
    bool alt = false;
    bool zero = false;
    std::int64_t width = -1;
    char group = 0;
    std::int64_t precision = -1;
    char frac_group = 0;   // the separator between a fraction's digits (3.14)
    char type = 0;
};

// default_align: '>' for numbers, '<' for a str (CPython's, which decides what a 0 before
// the width does)
Spec parse_spec(std::string_view s, char default_align = '>')
{
    Spec p;
    std::size_t i = 0;
    bool fill_given = false;
    auto is_align = [](char c) { return c == '<' || c == '>' || c == '=' || c == '^'; };
    if (!s.empty()) {
        std::size_t after = 0;
        decode(s, after);   // the fill may be any character
        if (after < s.size() && is_align(s[after])) {
            p.fill = std::string(s.substr(0, after));
            fill_given = true;
            p.align = s[after];
            i = after + 1;
        } else if (is_align(s[0])) {
            p.align = s[0];
            i = 1;
        }
    }
    if (i < s.size() && (s[i] == '+' || s[i] == '-' || s[i] == ' '))
        p.sign = s[i++];
    if (i < s.size() && s[i] == 'z') {
        p.no_neg_0 = true;
        ++i;
    }
    if (i < s.size() && s[i] == '#') {
        p.alt = true;
        ++i;
    }
    if (i < s.size() && s[i] == '0') {
        p.zero = true;
        ++i;
    }
    // a width or precision above sys.maxsize (a dynamic spec's): CPython's ValueError (get_integer)
    auto add_digit = [](std::int64_t& v, char c) {
        const int d = c - '0';
        if (v > (std::numeric_limits<std::int64_t>::max() - d) / 10)
            fault_message(FaultKind::ValueError, "Too many decimal digits in format string",
                          sizeof "Too many decimal digits in format string" - 1);
        v = v * 10 + d;
    };
    if (i < s.size() && ascii_digit(s[i])) {
        p.width = 0;
        while (i < s.size() && ascii_digit(s[i]))
            add_digit(p.width, s[i++]);
    }
    if (i < s.size() && (s[i] == ',' || s[i] == '_'))
        p.group = s[i++];
    if (i < s.size() && s[i] == '.') {
        ++i;
        if (i < s.size() && ascii_digit(s[i]))
            p.precision = 0;
        while (i < s.size() && ascii_digit(s[i]))
            add_digit(p.precision, s[i++]);
        if (i < s.size() && (s[i] == ',' || s[i] == '_'))
            p.frac_group = s[i++];
    }
    if (i < s.size())
        p.type = s[i];
    // 0 before the width: zeros as the fill unless one is given, after the sign unless an
    // alignment is given or the default is a str's (CPython 3.10 on: '010' left-aligns a str)
    if (p.zero) {
        if (!fill_given)
            p.fill = "0";
        if (p.align == 0 && default_align == '>')
            p.align = '=';
    }
    return p;
}

// separators every `size` digits of an integer part, from the right; with zero padding
// (min_width > 0) zeros are grouped in front until the part is at least that wide, as
// CPython's _PyUnicode_InsertThousandsGrouping does (never starting with a separator)
std::string grouped(const std::string& digits, char sep, int size, std::int64_t min_width = 0)
{
    std::string out;   // built from the right, reversed at the end
    std::int64_t remaining = static_cast<std::int64_t>(digits.size());
    bool first = true;
    for (;;) {
        const std::int64_t l = (std::min<std::int64_t>)(size, (std::max<std::int64_t>)((std::max)(remaining, min_width), 1));
        const std::int64_t zeros = (std::max<std::int64_t>)(0, l - remaining);
        const std::int64_t chars = (std::max<std::int64_t>)(0, (std::min)(remaining, l));
        if (!first)
            out += sep;
        for (std::int64_t k = 0; k < chars; ++k)
            out += digits[static_cast<std::size_t>(remaining - 1 - k)];
        out.append(static_cast<std::size_t>(zeros), '0');
        first = false;
        remaining -= chars;
        min_width -= l;
        if (remaining <= 0 && min_width <= 0)
            break;
        min_width -= 1;
    }
    std::reverse(out.begin(), out.end());
    return out;
}

// the width the integer part fills when zeros pad a grouped number (0 when they do not)
std::int64_t zero_group_width(const Spec& p, std::int64_t others)
{
    if (!(p.group && p.fill == "0" && p.align == '=' && p.width > 0))
        return 0;
    check_padding(p.width, 1);
    return p.width - others;
}

// std::to_chars into a buffer sized from the precision: a fixed form writes at most 309 digits
// before the point and `precision` after it, a scientific one `precision` and a short exponent
std::string to_chars_float(double a, std::chars_format f, int precision)
{
    std::string buf(static_cast<std::size_t>(precision) + 400, '\0');
    buf.resize(static_cast<std::size_t>(detail::float_chars(buf.data(), buf.data() + buf.size(), a, f, precision) - buf.data()));
    return buf;
}

// a float in 'g' form with p significant digits: CPython's rules for switching to e notation
// (with none_type, those of a spec with a precision and no type); # keeps trailing zeros
// and the point
std::string g_form(double a, int p, bool alt, bool none_type)
{
    const std::string s = to_chars_float(a, std::chars_format::scientific, p - 1);   // "d.ddde+XX"
    const auto e_at = s.find('e');
    const int exponent = std::atoi(s.c_str() + e_at + 1);
    std::string digits = s.substr(0, e_at);
    digits.erase(std::remove(digits.begin(), digits.end(), '.'), digits.end());
    const int decpt = exponent + 1;
    if (!alt)
        while (digits.size() > 1 && digits.back() == '0')
            digits.pop_back();
    const bool use_exp = decpt <= -4 || decpt > (none_type ? p - 1 : p);
    std::string out;
    if (use_exp) {
        out = digits.substr(0, 1);
        if (digits.size() > 1 || alt)
            out += "." + digits.substr(1);
        char ebuf[8];
        std::snprintf(ebuf, sizeof ebuf, "e%c%02d", exponent < 0 ? '-' : '+', std::abs(exponent));
        out += ebuf;
    } else if (decpt <= 0) {
        out = "0." + std::string(static_cast<std::size_t>(-decpt), '0') + digits;
    } else if (static_cast<std::size_t>(decpt) >= digits.size()) {
        out = digits + std::string(static_cast<std::size_t>(decpt) - digits.size(), '0');
        if (alt)
            out += ".";
    } else {
        out = digits.substr(0, static_cast<std::size_t>(decpt)) + "." + digits.substr(static_cast<std::size_t>(decpt));
    }
    if (none_type && out.find_first_of(".e") == std::string::npos)
        out += ".0";
    return out;
}

// the sign (and prefix) and the body, padded to the width as the spec says. Both are given over
// (moved in): the refusal of a padding past what a str can hold is a fault, whose longjmp may skip
// no string that holds memory (4.3)
std::string padded(const Spec& p, std::string sign, std::string body, char default_align)
{
    const std::int64_t n = code_points(sign) + code_points(body);
    const std::int64_t total = p.width - n;
    if (total <= 0)
        return sign + body;
    if (request_bytes(p.fill.size(), static_cast<std::uint64_t>(total)) > detail::max_own_bytes) [[unlikely]] {
        std::string().swap(sign);
        std::string().swap(body);
        check_padding(total, p.fill.size());
    }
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

str format_float(double v, std::string_view spec_text)
{
    const Spec p = parse_spec(spec_text);
    bool negative = std::signbit(v) && !std::isnan(v);
    double a = std::fabs(v);
    std::string body;
    const bool upper = p.type == 'E' || p.type == 'F' || p.type == 'G';
    auto chars = [&](std::chars_format f, int precision) { return to_chars_float(a, f, precision); };
    if (p.precision > std::numeric_limits<int>::max())
        fault_message(FaultKind::ValueError, "precision too big", sizeof "precision too big" - 1);
    if (p.type == '%')
        a *= 100.0;   // (an infinity past a float's range)
    if (std::isnan(a) || std::isinf(a)) {
        body = std::isnan(a) ? "nan" : "inf";
        if (p.type == '%')
            body += "%";
    } else {
        switch (p.type) {
        case 'f':
        case 'F':
            body = chars(std::chars_format::fixed, static_cast<int>(p.precision < 0 ? 6 : p.precision));
            if (p.alt && body.find('.') == std::string::npos)
                body += ".";
            break;
        case 'e':
        case 'E':
            body = chars(std::chars_format::scientific, static_cast<int>(p.precision < 0 ? 6 : p.precision));
            if (p.alt && body.find('.') == std::string::npos)
                body.insert(1, ".");
            break;
        case '%':
            body = chars(std::chars_format::fixed, static_cast<int>(p.precision < 0 ? 6 : p.precision));
            if (p.alt && body.find('.') == std::string::npos)
                body += ".";
            body += "%";
            break;
        case 'g':
        case 'G':
        case 'n':
            body = g_form(a, static_cast<int>(p.precision < 0 ? 6 : (p.precision == 0 ? 1 : p.precision)), p.alt, false);
            break;
        default:
            if (p.precision < 0) {   // as str() writes it; # puts a point in e notation
                body = to_text(a);
                if (p.alt && body.find('.') == std::string::npos)
                    body.insert(body.find('e') == std::string::npos ? body.size() : 1, ".");
            } else {   // like g, with at least one digit after the point when not in e notation
                body = g_form(a, static_cast<int>(p.precision == 0 ? 1 : p.precision), p.alt, true);
            }
        }
        // z: a negative value that rounds to zero loses its sign
        if (p.no_neg_0 && negative &&
            body.substr(0, body.find_first_of("eE")).find_first_not_of("0.%") == std::string::npos)
            negative = false;
    }
    if (upper)
        for (char& c : body)
            c = to_upper(c);
    if ((p.group || p.frac_group) && !std::isnan(a) && !std::isinf(a)) {   // the integer part's digits
        const std::size_t end = body.find_first_of(".eE%");
        const std::string digits = body.substr(0, end);
        std::string rest = end == std::string::npos ? "" : body.substr(end);
        if (p.frac_group && !rest.empty() && rest[0] == '.') {   // the fraction's, from the point on
            const std::size_t last = std::min(rest.find_first_not_of("0123456789", 1), rest.size());
            std::string fraction;
            for (std::size_t k = 1; k < last; ++k) {
                if (k > 1 && (k - 1) % 3 == 0)
                    fraction += p.frac_group;
                fraction += rest[k];
            }
            rest = "." + fraction + rest.substr(last);
        }
        const std::string sign = sign_of(p, negative);
        body = (p.group ? grouped(digits, p.group, 3, zero_group_width(p, code_points(sign) + code_points(rest))) : digits) + rest;
    }
    return str(padded(p, sign_of(p, negative), std::move(body), '>'));
}

// As the compiler builds a written-out % conversion's spec (Format_parse.percent).
str percent_spec(const str& flags, const str& conversion, const str& type, Int width, bool has_precision, Int precision)
{
    const std::string_view f = flags.view();
    bool minus = f.find('-') != std::string_view::npos;
    const bool plus = f.find('+') != std::string_view::npos, space = f.find(' ') != std::string_view::npos;
    const bool alt = f.find('#') != std::string_view::npos, zero = f.find('0') != std::string_view::npos;
    const char c = conversion.view()[0];
    std::int64_t w = width.value();
    if (w < 0) {
        minus = true;
        w = w == std::numeric_limits<std::int64_t>::min() ? 0 : -w;
    }
    if (precision.clamped() > INT32_MAX || precision.clamped() < INT32_MIN) [[unlikely]]   // CPython's precision is a C int
        fault(FaultKind::OverflowError, "Python int too large to convert to C int");
    const std::int64_t p = precision.value() < 0 ? 0 : precision.value();
    const bool numeric = std::string_view("diuxXoeEfFgG").find(c) != std::string_view::npos;
    std::string out;
    if (w > 0 && minus)
        out += '<';
    else if (w > 0 && !numeric)
        out += '>';
    if (numeric && plus)
        out += '+';
    else if (numeric && space)
        out += ' ';
    if (numeric && alt && c != 'd' && c != 'i' && c != 'u')
        out += '#';
    if (numeric && zero && !minus && w > 0)
        out += '0';
    if (w > 0)
        out += std::to_string(w);
    if (has_precision && std::string_view("diuxXo").find(c) == std::string_view::npos) {
        out += '.';
        out += std::to_string(p);
    }
    out += type.view();
    return str(std::move(out));
}

namespace {

// The digits of an integer by its magnitude, with its sign and the spec's prefix, padding and
// grouping (format_int and format_u64).
int spec_base(const Spec& p) { return p.type == 'x' || p.type == 'X' ? 16 : p.type == 'o' ? 8 : p.type == 'b' ? 2 : 10; }

str format_digits(const Spec& p, bool negative, std::string digits);

str format_magnitude(const Spec& p, bool negative, std::uint64_t m)
{
    const int base = spec_base(p);
    std::string digits;
    do {
        const int d = static_cast<int>(m % static_cast<std::uint64_t>(base));
        digits.insert(digits.begin(), static_cast<char>(d < 10 ? '0' + d : (p.type == 'X' ? 'A' : 'a') + d - 10));
        m /= static_cast<std::uint64_t>(base);
    } while (m != 0);
    return format_digits(p, negative, std::move(digits));
}

// the magnitude's digits in the spec's base laid out: sign, prefix, grouping, padding
str format_digits(const Spec& p, bool negative, std::string digits)
{
    const int base = spec_base(p);
    std::string prefix;
    if (p.alt && base != 10)
        prefix = std::string("0") + (p.type == 'X' ? 'X' : p.type);
    std::string sign = sign_of(p, negative) + prefix;
    if (p.group)
        digits = grouped(digits, p.group, base == 10 ? 3 : 4, zero_group_width(p, code_points(sign)));
    return str(padded(p, std::move(sign), std::move(digits), '>'));
}

}   // namespace

str format_int(Int v, std::string_view spec_text)
{
    const Spec p = parse_spec(spec_text);
    switch (p.type) {
    case 'e': case 'E': case 'f': case 'F': case 'g': case 'G': case '%':
        return format_float(to_float(v), spec_text);   // CPython takes float(v)
    case 'c':
        if (v.clamped() != v)   // (CPython reads a C long)
            fault_message(FaultKind::OverflowError, "Python int too large to convert to C long",
                          sizeof "Python int too large to convert to C long" - 1);
        if (v < 0 || v > 0x10FFFF)
            fault_message(FaultKind::OverflowError, "%c arg not in range(0x110000)",
                          sizeof "%c arg not in range(0x110000)" - 1);
        return str(padded(p, "", chr_unchecked(v.value()).text(), '>'));
    default:
        break;
    }
#if SNAKEHEAD_BIGINT
    if (!v.is_small()) {
        const bool negative = v.sign() < 0;
        const Int m = negative ? -v : v;
        const int base = spec_base(p);
        std::string digits = base == 10 ? bigint::to_decimal(m.word()) : bigint::to_base(m.word(), base, false);
        onward_if_raised();   // (past 4300 digits: as to_text(Int))
        if (p.type == 'X')
            for (char& c : digits)
                c = static_cast<char>(std::toupper(static_cast<unsigned char>(c)));
        return format_digits(p, negative, std::move(digits));
    }
#endif
    const bool negative = v.value() < 0;
    return format_magnitude(p, negative,
                            negative ? std::uint64_t(0) - static_cast<std::uint64_t>(v.value()) : static_cast<std::uint64_t>(v.value()));
}

str format_u64(std::uint64_t v, std::string_view spec_text)
{
    const Spec p = parse_spec(spec_text);
    switch (p.type) {
    case 'e': case 'E': case 'f': case 'F': case 'g': case 'G': case '%':
        return format_float(static_cast<double>(v), spec_text);
    case 'c':
        return format_int(widen_u64(v), spec_text);   // a code point is far below 2**63
    default:
        break;
    }
    return format_magnitude(p, false, v);
}

str format_int(Int v, const char* spec) { return format_int(v, std::string_view(spec)); }
str format_u64(std::uint64_t v, const char* spec) { return format_u64(v, std::string_view(spec)); }
str format_float(double v, const char* spec) { return format_float(v, std::string_view(spec)); }
str format_str(const str& s, const char* spec) { return format_str(s, std::string_view(spec)); }
str format_bool(bool v, const char* spec) { return format_bool(v, std::string_view(spec)); }

str format_str(const str& s, std::string_view spec_text)
{
    const Spec p = parse_spec(spec_text, '<');
    const str body = p.precision >= 0 ? s.slice(0, p.precision) : s;
    return str(padded(p, "", body.text(), '<'));
}

str format_bool(bool v, std::string_view spec_text)
{
    return format_int(v ? 1 : 0, spec_text);
}

namespace detail {

// The checks the compiler makes of a literal spec (format_spec_error in check.ml), with
// CPython's messages, for a spec made when the program runs.
std::string spec_problem(char kind, std::string_view s)
{
    // the order of CPython's parse_internal_render_format_spec, then of the type's own checks
    const char* type_name = kind == 'i' ? "int" : kind == 'b' ? "bool" : kind == 'f' ? "float" : "str";
    const std::size_t n = s.size();
    std::size_t i = 0;
    auto is_align = [](char c) { return c == '<' || c == '>' || c == '=' || c == '^'; };
    char align = 0;
    if (n > 0) {
        std::size_t after = 0;
        decode(s, after);
        if (after < n && is_align(s[after])) {
            align = s[after];
            i = after + 1;
        } else if (is_align(s[0])) {
            align = s[0];
            i = 1;
        }
    }
    auto take = [&](auto pred) -> char { return i < n && pred(s[i]) ? s[i++] : 0; };
    // the digits of a width or a precision: how many, -1 for one above sys.maxsize
    auto number = [&]() -> std::int64_t {
        const std::size_t start = i;
        std::int64_t v = 0;
        for (; i < n && ascii_digit(s[i]); ++i) {
            const int d = s[i] - '0';
            if (v > (std::numeric_limits<std::int64_t>::max() - d) / 10)
                return -1;
            v = v * 10 + d;
        }
        return static_cast<std::int64_t>(i - start);
    };
    const char* const too_many = "Too many decimal digits in format string";
    const char* const both = "Cannot specify both ',' and '_'.";
    const char sign = take([](char c) { return c == '+' || c == '-' || c == ' '; });
    const bool z = take([](char c) { return c == 'z'; }) != 0;
    const bool alt = take([](char c) { return c == '#'; }) != 0;
    take([](char c) { return c == '0'; });   // zero padding: allowed for every type
    if (number() < 0)
        return too_many;
    // a separator, of one kind: "_," and ",_" are errors, a second ',' is the type
    auto separator = [&](char& group) {
        group = take([](char c) { return c == ',' || c == '_'; });
        return !(group == ',' && i < n && s[i] == '_') && !(group == '_' && i < n && s[i] == ',');
    };
    char group = 0, frac_group = 0;
    if (!separator(group))
        return both;
    bool precision = false;
    char fraction = 0;
    if (take([](char c) { return c == '.'; })) {
        const std::int64_t digits = number();
        if (digits < 0)
            return too_many;
        if (!separator(frac_group))
            return both;
        if (digits == 0 && frac_group == 0)
            return "Format specifier missing precision";
        precision = digits > 0;
    }
    std::size_t after = i;
    const std::uint32_t type = i < n ? static_cast<std::uint32_t>(decode(s, after)) : 0;
    if (after < n)
        return "Invalid format specifier '" + std::string(s) + "' for object of type '" + type_name + "'";
    // a type as the messages show it
    auto shown = [](std::uint32_t c) {
        if (c > 32 && c < 128)
            return std::string(1, static_cast<char>(c));
        char hex[16];
        std::snprintf(hex, sizeof hex, "\\x%x", static_cast<unsigned>(c));
        return std::string(hex);
    };
    auto is_one_of = [&](std::string_view types) { return type != 0 && type < 128 && types.find(static_cast<char>(type)) != std::string_view::npos; };
    auto not_with = [&](char g) {
        return std::string("Cannot specify '") + g + "' with '" + shown(type != 0 ? type : static_cast<std::uint32_t>('s')) + "'.";
    };
    // (a str's type is 's' where none is given, a number's allows separators)
    if (group && !((type == 0 && kind != 's') || is_one_of("defgEG%F") || (group == '_' && is_one_of("boxX"))))
        return not_with(group);
    if (type == 'n' && frac_group)
        return not_with(frac_group);
    auto unknown = [&] { return "Unknown format code '" + shown(type) + "' for object of type '" + type_name + "'"; };
    if (kind == 's') {
        if (type != 0 && type != 's')
            return unknown();
        if (sign)
            return std::string(sign == ' ' ? "Space" : "Sign") + " not allowed in string format specifier";
        if (z)
            return "Negative zero coercion (z) not allowed in string format specifier";
        if (alt)
            return "Alternate form (#) not allowed in string format specifier";
        if (align == '=')
            return "'=' alignment not allowed in string format specifier";
        return "";
    }
    const bool as_float = is_one_of("eEfFgG%");
    if (kind == 'f')
        return type == 0 || as_float || type == 'n' ? std::string() : unknown();
    if (as_float)
        return "";   // the int as a float
    if (type != 0 && !is_one_of("bcdoxXn"))
        return unknown();
    if (precision)
        return "Precision not allowed in integer format specifier";
    if (z)
        return "Negative zero coercion (z) not allowed in integer format specifier";
    if (type == 'c' && (sign || alt))
        return std::string(sign ? "Sign" : "Alternate form (#)") + " not allowed with integer format specifier 'c'";
    return "";
}

}  // namespace detail

namespace detail {

std::int32_t single_code_point(const str& s)
{
    if (s.size().value() != 1)
        return -1;
    std::size_t at = 0;
    return static_cast<std::int32_t>(decode(s.view(), at));
}

// int() and float() take any Unicode decimal digit as its ASCII digit, as CPython does
// (_PyUnicode_TransformDecimalAndSpaceToASCII): `int("٣٤")` is 34. Decimal digits come in
// runs of ten from 0 (a Unicode stability policy), so a digit's value is its place in its run.
std::string ascii_digits(std::string_view text)
{
    std::string out;
    out.reserve(text.size());
    for (std::size_t at = 0; at < text.size();) {
        const std::size_t from = at;
        const char32_t c = decode(text, at);
#if defined(SNAKEHEAD_MCU)
        const int digit = c >= 0x80 ? unicode::decimal_value(c) : -1;
        if (digit >= 0) {
            out += static_cast<char>('0' + digit);
#else
        if (c >= 0x80 && (unicode::record(c).flags & unicode::decimal) != 0) {
            char32_t first = c;
            while ((unicode::record(first - 1).flags & unicode::decimal) != 0)
                --first;
            out += static_cast<char>('0' + (c - first) % 10);
#endif
        } else {
            out.append(text.substr(from, at - from));
        }
    }
    return out;
}

bool all_ascii(std::string_view text)
{
    return std::all_of(text.begin(), text.end(), [](char c) { return static_cast<unsigned char>(c) < 0x80; });
}

// The whitespace int() and float() strip: str.isspace's less U+001C to U+001F, which CPython
// leaves in the ASCII text its C parsers read (Py_ISSPACE has the six of C only).
bool is_number_space(char32_t c) { return is_space(c) && (c < 0x1C || c > 0x1F); }

int parse_int(std::string_view text, std::int64_t& out)
{
    if (!all_ascii(text)) {
        const std::string ascii = ascii_digits(text);
        if (ascii != text)
            return parse_int(ascii, out);
    }
    const std::string_view t = strip_view(text, true, true, is_number_space);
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

#if SNAKEHEAD_BIGINT
// (str.hpp) the text is well-formed: only its sign, prefix, underscores and spaces to take off
Int parse_big(std::string_view text, int base)
{
    const std::string ascii = all_ascii(text) ? std::string(text) : ascii_digits(text);
    const std::string_view t = strip_view(ascii, true, true, is_number_space);
    std::size_t at = 0;
    bool negative = false;
    if (at < t.size() && (t[at] == '+' || t[at] == '-'))
        negative = t[at++] == '-';
    int effective = base == 0 ? 10 : base;
    if (at + 1 < t.size() && t[at] == '0') {
        const char p = static_cast<char>(std::tolower(static_cast<unsigned char>(t[at + 1])));
        const int named = p == 'x' ? 16 : p == 'o' ? 8 : p == 'b' ? 2 : 0;
        if (named != 0 && (base == 0 || base == named)) {
            effective = named;
            at += 2;
        }
    }
    std::string digits;
    digits.reserve(t.size() - at);
    for (std::size_t i = at; i < t.size(); ++i)
        if (t[i] != '_')
            digits += t[i];
    return Int::of_word(bigint::from_digits(digits, effective, negative));
}
#endif

// The value of a digit c in a base up to 36, or -1 when c is not one.
int digit_value(char c)
{
    if (c >= '0' && c <= '9')
        return c - '0';
    if (c >= 'a' && c <= 'z')
        return c - 'a' + 10;
    if (c >= 'A' && c <= 'Z')
        return c - 'A' + 10;
    return -1;
}

int parse_int_base(std::string_view text, int base, std::int64_t& out)
{
    if (base != 0 && (base < 2 || base > 36))
        return 3;
    if (!all_ascii(text)) {
        const std::string ascii = ascii_digits(text);
        if (ascii != text)
            return parse_int_base(ascii, base, out);
    }
    const std::string_view t = strip_view(text, true, true, is_number_space);
    std::size_t at = 0;
    bool negative = false;
    if (at < t.size() && (t[at] == '+' || t[at] == '-'))
        negative = t[at++] == '-';
    // base 0: a prefix names the base; without one, an initial 0 allows only zeros (CPython's
    // "leading zeros in decimal integer literals are not permitted"). A base in 2..36 takes only
    // the prefix that names it, as CPython does (so int("0b1", 16) is 177).
    int effective = base == 0 ? 10 : base;
    bool leading_zero_decimal = false;
    bool after_prefix = false;
    if (at + 1 < t.size() && t[at] == '0') {
        const char p = t[at + 1];
        if (base == 0 || base == 16) {
            if (p == 'x' || p == 'X') {
                effective = 16;
                at += 2;
                after_prefix = true;
            }
        }
        if (!after_prefix && (base == 0 || base == 8) && (p == 'o' || p == 'O')) {
            effective = 8;
            at += 2;
            after_prefix = true;
        }
        if (!after_prefix && (base == 0 || base == 2) && (p == 'b' || p == 'B')) {
            effective = 2;
            at += 2;
            after_prefix = true;
        }
        if (!after_prefix && base == 0)
            leading_zero_decimal = true;
    }
    // the magnitude, up to 2**63 (the most negative value)
    const std::uint64_t limit = negative ? 9223372036854775808ULL : 9223372036854775807ULL;
    std::uint64_t magnitude = 0;
    bool overflow = false;
    bool any_nonzero = false;
    bool seen_digit = false;
    bool last_was_digit = after_prefix;   // an underscore may follow the prefix
    for (std::size_t i = at; i < t.size(); ++i) {
        const char c = t[i];
        if (c == '_') {
            // only between two digits, or after a prefix, as in a literal
            if (!last_was_digit || i + 1 == t.size())
                return 1;
            const int next = digit_value(t[i + 1]);
            if (next < 0 || next >= effective)
                return 1;
            last_was_digit = false;
            continue;
        }
        const int d = digit_value(c);
        if (d < 0 || d >= effective)
            return 1;
        seen_digit = true;
        if (d != 0)
            any_nonzero = true;
        const auto digit = static_cast<std::uint64_t>(d);
        if (magnitude > (limit - digit) / static_cast<std::uint64_t>(effective))
            overflow = true;   // keeps reading: a later bad character is still a ValueError
        else
            magnitude = magnitude * static_cast<std::uint64_t>(effective) + digit;
        last_was_digit = true;
    }
    if (!seen_digit || (leading_zero_decimal && any_nonzero))
        return 1;
    if (overflow)
        return 2;
    out = negative ? static_cast<std::int64_t>(0 - magnitude) : static_cast<std::int64_t>(magnitude);
    return 0;
}

bool parse_float(std::string_view text, double& out)
{
    if (!all_ascii(text)) {
        const std::string ascii = ascii_digits(text);
        if (ascii != text)
            return parse_float(ascii, out);
    }
    const std::string_view t = strip_view(text, true, true, is_number_space);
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
        value = std::numeric_limits<double>::quiet_NaN();   // positive, as CPython's float("nan")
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

// The module re's places (snakehead/re.hpp): between a str's code points and its bytes.
namespace re {

std::int64_t offset_of_index(const str& s, std::int64_t index)
{
    const StrObject* o = s.object();
    if (o == nullptr || o->length == static_cast<std::int64_t>(o->size))
        return index;
    if (index >= o->length)
        return static_cast<std::int64_t>(o->size);
    return static_cast<std::int64_t>(offset_of(s, index));
}

std::int64_t index_of_offset(const str& s, std::int64_t offset)
{
    StrObject* o = s.object();
    if (o == nullptr || o->length == static_cast<std::int64_t>(o->size))
        return offset;
    std::int64_t low = 0;   // the largest k whose code point k * index_step is not past the offset
    std::size_t from = 0;
    if (o->indexed) {
        for (std::int64_t high = o->length / index_step; low < high;) {
            const std::int64_t k = low + (high - low + 1) / 2;
            const std::size_t at = indexed_offset(o, k);
            if (static_cast<std::int64_t>(at) <= offset) {
                low = k;
                from = at;
            } else {
                high = k - 1;
            }
        }
    }
    return low * index_step + code_points(s.view().substr(from, static_cast<std::size_t>(offset) - from));
}

str part_of(const str& s, std::int64_t a, std::int64_t b)
{
    const std::string_view t = s.view();
    if (a == 0 && b == static_cast<std::int64_t>(t.size()))
        return s;
    return str(t.substr(static_cast<std::size_t>(a), static_cast<std::size_t>(b - a)));
}

}  // namespace re

}  // namespace snakehead
