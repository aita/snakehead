// SPDX-License-Identifier: MIT AND PSF-2.0
// Snakehead runtime, str: construction, the methods, repr(), float().
//
// Adapted from CPython 3.14:
// - grouped() (format()'s thousands separators) from Objects/unicodeobject.c's
//   _PyUnicode_InsertThousandsGrouping: one fixed group size and a one-byte separator, built
//   into a std::string from the right and reversed, with no separate counting pass;
// - g_form()'s choice of exponent notation (decpt <= -4 or decpt > precision, one less with
//   no type) from Python/pystrtod.c's format_float_short: digits from std::to_chars.
// (what is adapted for the case mappings is in the core, core_text.cpp.)
// Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Copyright (c) Corporation
// for National Research Initiatives (unicodeobject.c says so). Used under the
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
#include <cstring>
#include <limits>
#include <memory>
#include <string>
#include <string_view>
#include <utility>
#include <vector>
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/str.hpp"
#include "snakehead/bigint.hpp"
#include "snakehead/core/bytes.hpp"
#include "snakehead/core/text.hpp"
#include "snakehead/core/unicode.hpp"
#endif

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

// The core's operations on text (snakehead/core/text.hpp, bytes.hpp) over views and strings
bool continuation(char b) { return snk_utf8_is_continuation(b); }
std::int64_t code_points(std::string_view t) { return snk_utf8_length(t.data(), t.size()); }
// The byte offset n code points after byte `at`, where one starts, and n before the end.
std::size_t forward(std::string_view t, std::size_t at, std::int64_t n) { return snk_utf8_forward(t.data(), t.size(), at, n); }
std::size_t backward(std::string_view t, std::int64_t n) { return snk_utf8_backward(t.data(), t.size(), n); }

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
    const snk_utf8_point p = snk_utf8_decode(t.data(), t.size(), at);
    at = p.next;
    return p.code;
}
void encode(char32_t c, std::string& out)
{
    char bytes[snk_utf8_max];
    const std::size_t n = snk_utf8_encode(c, bytes, 0);
    if (n == 1)
        out += bytes[0];
    else
        out.append(bytes, n);
}
bool is_space(char32_t c) { return snk_is_space(c); }

// The first match of p in t at `from` or after, and the last one: npos without one
static_assert(std::string_view::npos == snk_not_found);
std::size_t find_in(std::string_view t, std::string_view p, std::size_t from = 0)
{
    return snk_bytes_find(t.data(), t.size(), p.data(), p.size(), from);
}
std::size_t rfind_in(std::string_view t, std::string_view p) { return snk_bytes_rfind(t.data(), t.size(), p.data(), p.size()); }
std::int64_t count_in(std::string_view t, std::string_view p) { return snk_bytes_count(t.data(), t.size(), p.data(), p.size()); }

std::string_view strip_view(std::string_view t, bool left, bool right)
{
    const snk_range r = snk_text_strip(t.data(), t.size(), left, right);
    return t.substr(r.begin, r.end - r.begin);
}

// t without its first word (its code points up to whitespace), or without its last.
std::string_view strip_word(std::string_view t, bool last)
{
    const snk_range r = snk_text_strip_word(t.data(), t.size(), last);
    return t.substr(r.begin, r.end - r.begin);
}

// The text of a number without the whitespace int() and float() take around it.
std::string_view strip_number(std::string_view t)
{
    const snk_range r = snk_text_strip_number(t.data(), t.size());
    return t.substr(r.begin, r.end - r.begin);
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
    const auto member = [&](char32_t c) { return std::find(set.begin(), set.end(), c) != set.end(); };
    std::size_t begin = 0, end = t.size();
    while (left && begin < end) {
        std::size_t next = begin;
        if (!member(decode(t, next)))
            break;
        begin = next;
    }
    while (right && end > begin) {
        const std::size_t start = snk_utf8_back(t.data(), end);
        std::size_t at = start;
        if (!member(decode(t, at)))
            break;
        end = start;
    }
    return str(t.substr(begin, end - begin));
}

}  // namespace

#if defined(SNAKEHEAD_GC_MINI)
str str::of_literal(const char* text, std::size_t) { return str(std::string_view(text)); }
#else
namespace {
constexpr std::size_t literal_slots = 2048, literal_most = 64;
constinit std::atomic<StrObject*> literals[literal_slots] = {};
}  // namespace

str str::of_literal(const char* text, std::size_t n)
{
    if (n < 2 || n > literal_most)
        return str(std::string_view(text));   // (one ASCII character, or none, is static already)
    const auto address = static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(text));
    std::atomic<StrObject*>& slot = literals[(address * 0x9E3779B97F4A7C15u) >> 53];
    StrObject* o = slot.load(std::memory_order_acquire);
    if (o == nullptr) {
        const std::string_view t(text);
        if (t.size() != n)
            return str(t);
        // never freed: as many as the program has literals, at most one a slot
        void* const cell = std::malloc(sizeof(StrObject) + n + 1);
        if (cell == nullptr)
            return str(t);
        StrObject* const made = ::new (cell) StrObject(&StrObject::gc_type, n);
        made->length = code_points(t);
        std::memcpy(made->data(), text, n + 1);
        if (slot.compare_exchange_strong(o, made, std::memory_order_acq_rel, std::memory_order_acquire))
            return of_object(made);
        std::free(cell);   // another thread's is there now
    }
    if (o->size == n && std::memcmp(o->data(), text, n + 1) == 0)
        return of_object(o);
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
SNK_FORCE_INLINE void copy_text(char* to, const char* from, std::size_t n) { snk_bytes_copy(to, from, n); }

// The next place of s in t from `from`: of one byte (a separator, mostly) by a look at the first
// few bytes before memchr is called.
SNK_FORCE_INLINE std::size_t find_next(std::string_view t, std::string_view s, std::size_t from)
{
    return s.size() == 1 ? snk_bytes_find_near(t.data(), t.size(), s[0], from) : find_in(t, s, from);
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

bool str::contains(const str& part) const { return find_in(view(), part.view()) != std::string_view::npos; }
bool str::startswith(const str& prefix) const { return view().starts_with(prefix.view()); }
bool str::endswith(const str& suffix) const { return view().ends_with(suffix.view()); }

Int str::find(const str& part) const
{
    const std::size_t at = find_in(view(), part.view());
    return at == std::string_view::npos ? -1 : code_points(view().substr(0, at));
}

Int str::count(const str& part) const
{
    const std::string_view t = view(), p = part.view();
    if (p.empty())
        return size().value() + 1;
    return count_in(t, p);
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

str str::strip() const { return str(strip_view(view(), true, true)); }
str str::lstrip() const { return str(strip_view(view(), true, false)); }
str str::rstrip() const { return str(strip_view(view(), false, true)); }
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

str str::join(const list<str>& parts) const
{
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
    char piece[256];
    for (std::size_t at = 0; at < t.size();) {
        const snk_piece p = snk_text_repr(piece, sizeof piece, t.data(), t.size(), quote, at);
        out.append(piece, p.size);
        at = p.at;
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

bool ascii_lower(char c) { return snk_ascii_is_lower(c); }
bool ascii_upper(char c) { return snk_ascii_is_upper(c); }
bool ascii_digit(char c) { return snk_ascii_is_digit(c); }
char to_upper(char c) { return snk_ascii_to_upper(c); }
char to_lower(char c) { return snk_ascii_to_lower(c); }

std::string repeated(std::string_view unit, std::int64_t n)
{
    std::string out;
    for (std::int64_t k = 0; k < n; ++k)
        out += unit;
    return out;
}

}  // namespace

// -- case and class methods on any text (CPython's unicodeobject.c, with its tables) -------

namespace {

// t in another case, by the core
str mapped(std::string_view t, snk_case how)
{
    std::string out;
    char piece[256];
    bool cased = false;
    for (std::size_t at = 0; at < t.size();) {
        const snk_case_piece p = snk_text_map_case(piece, sizeof piece, t.data(), t.size(), how, at, cased);
        out.append(piece, p.size);
        at = p.at;
        cased = p.cased;
    }
    return str(std::move(out));
}

// An ASCII text through snk_bytes_upper or snk_bytes_lower
str mapped_ascii(std::string_view t, void (*map)(char*, const char*, std::size_t))
{
    std::string out(t);
    map(out.data(), out.data(), out.size());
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
        return mapped_ascii(t, snk_bytes_upper);
    return mapped(t, SNK_CASE_UPPER);
}

str str::lower() const
{
    const std::string_view t = view();
    if (all_ascii())
        return mapped_ascii(t, snk_bytes_lower);
    return mapped(t, SNK_CASE_LOWER);
}

str str::casefold() const
{
    const std::string_view t = view();
    if (all_ascii())
        return mapped_ascii(t, snk_bytes_lower);
    return mapped(t, SNK_CASE_FOLD);
}

// the first code point in title case, the rest lowered (CPython 3.8 and later)
str str::capitalize() const
{
    const std::string_view t = view();
    if (all_ascii())
        return mapped_ascii(t, [](std::size_t i, char c) { return i == 0 ? to_upper(c) : to_lower(c); });
    return mapped(t, SNK_CASE_CAPITALIZE);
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
    return mapped(t, SNK_CASE_TITLE);
}

// uppercase code points lowered, lowercase ones uppercased, the others (titlecase too) kept
str str::swapcase() const
{
    const std::string_view t = view();
    if (all_ascii())
        return mapped_ascii(t, [](std::size_t, char c) { return ascii_lower(c) ? to_upper(c) : to_lower(c); });
    return mapped(t, SNK_CASE_SWAP);
}

bool str::all_have(std::uint16_t properties) const { return snk_text_all_have(view().data(), view().size(), properties); }

bool str::isdigit_() const { return all_have(SNK_UNICODE_DIGIT); }
bool str::isdecimal_() const { return all_have(SNK_UNICODE_DECIMAL); }
bool str::isnumeric_() const { return all_have(SNK_UNICODE_NUMERIC); }
bool str::isalpha_() const { return all_have(SNK_UNICODE_ALPHA); }
bool str::isalnum_() const { return all_have(SNK_UNICODE_ALPHA | SNK_UNICODE_DECIMAL | SNK_UNICODE_DIGIT | SNK_UNICODE_NUMERIC); }
bool str::isprintable_() const { return view().empty() || all_have(SNK_UNICODE_PRINTABLE); }

// at least one code point with the `cased` property, and none with an `other` one
bool str::cased_as(std::uint16_t cased, std::uint16_t other) const
{
    return snk_text_cased_as(view().data(), view().size(), cased, other);
}

bool str::isupper_() const { return cased_as(SNK_UNICODE_UPPER, SNK_UNICODE_LOWER | SNK_UNICODE_TITLE); }
bool str::islower_() const { return cased_as(SNK_UNICODE_LOWER, SNK_UNICODE_UPPER | SNK_UNICODE_TITLE); }
bool str::istitle_() const { return snk_text_is_title(view().data(), view().size()); }
bool str::isidentifier_() const { return snk_text_is_identifier(view().data(), view().size()); }
bool str::isspace_() const { return snk_text_is_space(view().data(), view().size()); }
bool str::isascii_() const { return snk_bytes_is_ascii(view().data(), view().size()); }

// left and right padding to a width in code points; CPython's center puts the odd one on the
// left when the width is odd
str str::padded(Int width, std::string_view fill, char how) const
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
    const std::size_t at = rfind_in(view(), part.view());
    return at == std::string_view::npos ? -1 : code_points(view().substr(0, at));
}

namespace {
// The bounds of s[start:end] in code points (start may be past the end)
void adjust(Bound start, Bound end, std::int64_t n, std::int64_t& a, std::int64_t& b)
{
    const snk_bounds r = snk_adjust_range(start.given, start.value, end.given, end.value, n);
    a = r.begin;
    b = r.end;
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
    const std::size_t at = find_in(t.substr(from, to - from), part.view());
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
    const std::size_t at = rfind_in(t.substr(from, to - from), part.view());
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
    return count_in(t.substr(from, to - from), part.view());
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
    if (tabsize.value() > INT32_MAX || tabsize.value() < INT32_MIN) [[unlikely]]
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
    const std::size_t at = from_right ? rfind_in(t, s) : find_in(t, s);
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
        for (std::size_t at = find_in(t, s); at != std::string_view::npos && left > 0; at = find_in(t, s, from), --left) {
            parts.push_back(t.substr(from, at - from));
            from = at + s.size();
        }
        parts.push_back(t.substr(from));
    } else {
        std::size_t to = t.size();
        while (left > 0 && to >= s.size()) {
            const std::size_t at = rfind_in(t.substr(0, to), s);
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
    list<str> out;
    if (!from_right) {
        for (std::string_view rest = strip_view(t, true, false); !rest.empty();) {
            // (past maxsplit: the rest, its trailing whitespace kept)
            const std::string_view after = left == 0 ? std::string_view() : strip_word(rest, false);
            out.append(part_of(*this, rest.substr(0, rest.size() - after.size())));
            rest = strip_view(after, true, false);
            --left;
        }
    } else {
        for (std::string_view rest = strip_view(t, false, true); !rest.empty();) {
            const std::string_view before = left == 0 ? std::string_view() : strip_word(rest, true);
            out.append(part_of(*this, rest.substr(before.size())));
            rest = strip_view(before, false, true);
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
        if (!snk_is_line_break(c))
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
        p.precision = 0;
        while (i < s.size() && ascii_digit(s[i]))
            add_digit(p.precision, s[i++]);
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
    return p.group && p.fill == "0" && p.align == '=' && p.width > 0 ? p.width - others : 0;
}

// std::to_chars into a buffer sized from the precision: a fixed form writes at most 309 digits
// before the point and `precision` after it, a scientific one `precision` and a short exponent
std::string to_chars_float(double a, std::chars_format f, int precision)
{
    std::string buf(static_cast<std::size_t>(precision) + 400, '\0');
    const auto r = std::to_chars(buf.data(), buf.data() + buf.size(), a, f, precision);
    if (r.ec != std::errc())
        return std::string();   // (the size above is enough: this is a bug if it happens)
    buf.resize(static_cast<std::size_t>(r.ptr - buf.data()));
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
            a *= 100.0;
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
    if (p.group && !std::isnan(a) && !std::isinf(a)) {   // the integer part's digits
        const std::size_t end = body.find_first_of(".eE%");
        const std::string digits = body.substr(0, end);
        const std::string rest = end == std::string::npos ? "" : body.substr(end);
        const std::string sign = sign_of(p, negative);
        body = grouped(digits, p.group, 3, zero_group_width(p, code_points(sign) + code_points(rest))) + rest;
    }
    return str(padded(p, sign_of(p, negative), body, '>'));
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
        w = -w;
    }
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
    const std::string sign = sign_of(p, negative) + prefix;
    if (p.group)
        digits = grouped(digits, p.group, base == 10 ? 3 : 4, zero_group_width(p, code_points(sign)));
    return str(padded(p, sign, digits, '>'));
}

}   // namespace

str format_int(Int v, std::string_view spec_text)
{
    const Spec p = parse_spec(spec_text);
    switch (p.type) {
    case 'e': case 'E': case 'f': case 'F': case 'g': case 'G': case '%':
        return format_float(to_float(v), spec_text);   // CPython takes float(v)
    case 'c':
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
    const char* type_name = kind == 'i' ? "int" : kind == 'f' ? "float" : "str";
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
    const char sign = take([](char c) { return c == '+' || c == '-' || c == ' '; });
    const bool z = take([](char c) { return c == 'z'; }) != 0;
    const bool alt = take([](char c) { return c == '#'; }) != 0;
    take([](char c) { return c == '0'; });   // zero padding: allowed for every type
    while (i < n && ascii_digit(s[i]))
        ++i;
    const char group = take([](char c) { return c == ',' || c == '_'; });
    bool precision = false;
    if (take([](char c) { return c == '.'; })) {
        const std::size_t start = i;
        while (i < n && ascii_digit(s[i]))
            ++i;
        if (i == start)
            return "Format specifier missing precision";
        precision = true;
    }
    const char type = i < n ? s[i++] : 0;
    if (i < n)
        return "Invalid format specifier '" + std::string(s) + "' for object of type '" + type_name + "'";
    auto unknown = [&] { return std::string("Unknown format code '") + type + "' for object of type '" + type_name + "'"; };
    const std::string_view int_types = "bcdoxXn", float_types = "eEfFgGn%";
    if (kind == 's') {
        if (type != 0 && type != 's')
            return unknown();
        if (sign)
            return "Sign not allowed in string format specifier";
        if (z)
            return "Negative zero coercion (z) not allowed in format specifier";
        if (alt)
            return "Alternate form (#) not allowed in string format specifier";
        if (group)
            return std::string("Cannot specify '") + group + "' with 's'.";
        if (align == '=')
            return "'=' alignment not allowed in string format specifier";
        return "";
    }
    if (kind == 'f') {
        if (type != 0 && float_types.find(type) == std::string_view::npos)
            return unknown();
        if (type == 'n' && group)
            return std::string("Cannot specify '") + group + "' with 'n'.";
        return "";
    }
    if (type != 0 && int_types.find(type) == std::string_view::npos && float_types.find(type) == std::string_view::npos)
        return unknown();
    if (type != 0 && float_types.find(type) != std::string_view::npos && type != 'n')
        return "";   // the int as a float
    if (z)
        return "Negative zero coercion (z) not allowed in integer format specifier";
    if (precision)
        return "Precision not allowed in integer format specifier";
    if (type == 'c' && (sign || alt))
        return std::string(sign ? "Sign" : "Alternate form (#)") + " not allowed with integer format specifier 'c'";
    if ((type == 'c' || type == 'n') && group)
        return std::string("Cannot specify '") + group + "' with '" + type + "'.";
    if ((type == 'b' || type == 'o' || type == 'x' || type == 'X') && group == ',')
        return std::string("Cannot specify ',' with '") + type + "'.";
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
// (_PyUnicode_TransformDecimalAndSpaceToASCII): `int("٣٤")` is 34.
std::string ascii_digits(std::string_view text)
{
    std::string out(text.size(), '\0');
    out.resize(snk_text_ascii_digits(out.data(), text.data(), text.size()));
    return out;
}

bool all_ascii(std::string_view text) { return snk_bytes_is_ascii(text.data(), text.size()); }

// (str.hpp) what the core's parser says, as parse_int and parse_int_base return it
int parse_status(const snk_parsed& p, std::int64_t& out)
{
    switch (p.status) {
    case SNK_OK: out = p.value; return 0;
    case SNK_ERR_RANGE: return 2;
    case SNK_ERR_BASE: return 3;
    default: return 1;
    }
}

int parse_int(std::string_view text, std::int64_t& out)
{
    if (all_ascii(text))
        return parse_status(snk_text_parse_int(text.data(), text.size()), out);
    const std::string ascii = ascii_digits(text);
    return parse_status(snk_text_parse_int(ascii.data(), ascii.size()), out);
}

#if SNAKEHEAD_BIGINT
// (str.hpp) the text is well-formed: only its sign, prefix, underscores and spaces to take off
Int parse_big(std::string_view text, int base)
{
    const std::string ascii = all_ascii(text) ? std::string(text) : ascii_digits(text);
    const std::string_view t = strip_number(ascii);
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

int parse_int_base(std::string_view text, int base, std::int64_t& out)
{
    if (all_ascii(text))
        return parse_status(snk_text_parse_int_base(text.data(), text.size(), base), out);
    const std::string ascii = ascii_digits(text);
    return parse_status(snk_text_parse_int_base(ascii.data(), ascii.size(), base), out);
}

bool parse_float(std::string_view text, double& out)
{
    if (!all_ascii(text)) {
        const std::string ascii = ascii_digits(text);
        if (ascii != text)
            return parse_float(ascii, out);
    }
    const std::string_view t = strip_number(text);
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

}  // namespace snakehead
