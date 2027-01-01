// SPDX-License-Identifier: MIT
// Snakehead runtime, str: construction, the methods, repr(), format(), float().
//
// What is adapted from CPython is in the core: core_text.cpp, core_number.cpp.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <algorithm>
#include <array>
#include <atomic>
#include <bit>
#include <cmath>
#include <cstdint>
#include <cstdlib>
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
#include "snakehead/core/message.hpp"
#include "snakehead/core/bytes.hpp"
#include "snakehead/core/hash.hpp"
#include "snakehead/core/number.hpp"
#include "snakehead/core/text.hpp"
#include "snakehead/core/unicode.hpp"
#endif
#include "bounds.hpp"
#include "message.hpp"

namespace snakehead {

const GcType StrObject::gc_type = heap_type<StrObject>();
const Descriptor StrObject::descriptor{"str", nullptr, &StrObject::gc_type, "builtins", type_id("builtins", "str"),
                                       Kind::Str, 0, object_offset_of<StrObject>};

str type_attr_name(const Descriptor* d) { return str(type_short_name(d)); }

str type_attr_qualname(const Descriptor* d) { return str(type_qual_name(d)); }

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
    bool enum_ = d->kind == Kind::Enum;
    for (const Descriptor* b = d; b != nullptr && !enum_; b = b->base)   // (one of dynamic code: a class derived from stdlib/_enum.py's)
        enum_ = b->module != nullptr && std::strcmp(b->module, "_enum") == 0;
    bool flag = false;
    for (const Descriptor* b = d; b != nullptr && enum_ && !flag; b = b->base)   // (stdlib/_flags.py's Flag)
        flag = b->module != nullptr && std::strcmp(b->module, "_flags") == 0 && type_short_name(b) == std::string_view("Flag");
    std::string out = flag ? "<flag '" : enum_ ? "<enum '" : "<class '";
    if (d->module != nullptr && std::strcmp(d->module, "builtins") != 0 && !enum_) {
        out += d->module;
        out += '.';
    }
    out += enum_ ? type_short_name(d) : type_qual_name(d);   // (EnumType's repr has the __name__)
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
    if (o->all_ascii())
        return static_cast<std::size_t>(i);
    const std::string_view t(o->data(), o->size);
    const std::int64_t length = o->points();
    if (length - i <= index_step || (!o->indexed && i > length / 2))
        return backward(t, length - i);
    if (o->indexed && i >= index_step)
        return forward(t, indexed_offset(o, i / index_step), i % index_step);
    return forward(t, 0, i);
}

// The byte offset of code point b of an indexed or short str, where code point a <= b starts at byte `from`: walked
// on from there where that is no farther than a look-up's own walk may be.
std::size_t offset_after(const str& s, std::size_t from, std::int64_t a, std::int64_t b)
{
    const StrObject* const o = s.object();
    if (o != nullptr && !o->all_ascii() && b - a <= index_step)
        return forward(s.view(), from, b - a);
    return offset_of(s, b);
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

std::string_view strip_chars(std::string_view t, std::string_view chars, bool left, bool right)
{
    const snk_range r = snk_text_strip_set(t.data(), t.size(), chars.data(), chars.size(), left, right);
    return t.substr(r.begin, r.end - r.begin);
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

std::size_t literal_slot(const char* text)
{
    const auto address = static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(text));
    return static_cast<std::size_t>((address * 0x9E3779B97F4A7C15u) >> 51);
}
// Whether n > 2 bytes are the same: a literal's few, without a call
bool same_bytes(const char* a, const char* b, std::size_t n)
{
    const auto differ = [&]<class W>(W, std::size_t at) {
        W x, y;
        std::memcpy(&x, a + at, sizeof(W));
        std::memcpy(&y, b + at, sizeof(W));
        return x != y;
    };
    if (n > 32) [[unlikely]]
        return std::memcmp(a, b, n) == 0;
    if (n >= 8) {
        for (std::size_t i = 0; i + 8 < n; i += 8)
            if (differ(std::uint64_t{}, i))
                return false;
        return !differ(std::uint64_t{}, n - 8);
    }
    if (n >= 4)
        return !differ(std::uint32_t{}, 0) && !differ(std::uint32_t{}, n - 4);
    return !differ(std::uint16_t{}, 0) && !differ(std::uint16_t{}, n - 2);
}
#if defined(__clang__) || defined(__GNUC__)
[[gnu::noinline]]
#endif
str make_literal(const char* text, std::size_t n);
}  // namespace

str str::of_literal(const char* text, std::size_t n)
{
    if (n < 2) [[unlikely]]
        return str(std::string_view(text));   // (one ASCII character, or none, is static already)
    if (Literal* const l = literals[literal_slot(text)].load(std::memory_order_acquire); l != nullptr && l->address == text && l->o.size == n && same_bytes(l->o.data(), text, n + 1)) [[likely]]
        return of_object(&l->o);
    return make_literal(text, n);
}

namespace {
// ... of one that is not made yet, or not in the first place it looks at
str make_literal(const char* text, std::size_t n)
{
    const std::size_t first = literal_slot(text);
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
            made->o.set_text(n, code_points(t));
            std::memcpy(made->o.data(), text, n + 1);
            if (slot.compare_exchange_strong(l, made, std::memory_order_acq_rel, std::memory_order_acquire))
                return str::of_object(&made->o);
            std::free(cell);   // another thread's is there now
        }
        if (l->address != text)
            continue;
        if (l->o.size == n && std::memcmp(l->o.data(), text, n + 1) == 0)
            return str::of_object(&l->o);
        break;   // (an array that has changed: no literal)
    }
    return str(std::string_view(text));
}
}  // namespace
#endif

namespace {
template <std::size_t... I>
constexpr detail::ShortStrs ascii_strs(std::index_sequence<I...>)
{
    return {{{StrObject(&StrObject::gc_type, 1), {static_cast<char>(I)}}..., {StrObject(&StrObject::gc_type, 0), {}}}};
}
}  // namespace
constinit std::conditional_t<StrObject::keeps_hash, detail::ShortStrs, const detail::ShortStrs> detail::short_strs = ascii_strs(std::make_index_sequence<detail::empty_str>());

namespace {
// The bytes of a str's cell.
std::size_t cell_bytes(std::size_t size, std::int64_t length)
{
    return sizeof(StrObject) + (wants_index(size, length)
                                    ? index_at(size) + static_cast<std::size_t>(length / index_step) * sizeof(std::uint32_t)
                                    : size + 1);
}

// A new str object in a cell of `bytes`, its text not written: the cell is zeroed, so the NUL
// and the unknown offsets are there.
StrObject* blank(std::size_t bytes, std::size_t size, std::int64_t length, bool index)
{
    void* p = allocate_text(bytes, sizeof(StrObject), size);   // (the text is the caller's to write, at once)
    Object* typed = detail::typed_cell<StrObject>(p);
    detail::adopt(p, typed);
    auto* o = detail::construct_typed<StrObject>(p);
    o->set_text(size, length, index);
    return o;
}

// ... with the room it needs, its offsets too
StrObject* blank(std::size_t size, std::int64_t length) { return blank(cell_bytes(size, length), size, length, wants_index(size, length)); }

StrObject* joined(const str& a, const str& b)
{
    const std::string_view x = a.view(), y = b.view();
    const std::size_t size = x.size() + y.size();
    const std::int64_t length = a.size().value() + b.size().value();
    StrObject* const o = blank(size, length);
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
            return detail::short_str(detail::empty_str);
        if (static_cast<unsigned char>(text[0]) < 0x80)
            return detail::short_str(static_cast<unsigned char>(text[0]));
    }
    StrObject* const o = blank(text.size(), length);
    std::memcpy(o->data(), text.data(), text.size());
    return o;
}
StrObject* new_str(std::string_view text) { return new_str(text, code_points(text)); }

// A str of a part of `whole`, whose code points need no count where `whole` is all ASCII.
str part_of(const str& whole, std::string_view text)
{
    const StrObject* const o = whole.object();
    const bool ascii_only = o == nullptr || o->all_ascii();
    return str::of_object(new_str(text, ascii_only ? static_cast<std::int64_t>(text.size()) : code_points(text)));
}

// A str of `size` bytes and `length` code points, which write(char*) writes in its place.
template <class Write>
str written(std::size_t size, std::int64_t length, Write write)
{
    if (size <= 1) {   // (an object of static storage, if it is ASCII)
        char one[1];
        write(one);
        return str::of_object(new_str(std::string_view(one, size), length));
    }
    StrObject* const o = blank(size, length);
    write(o->data());
    return str::of_object(o);
}
[[noreturn]] void past_the_heap() { fatal(Fatal::memory, "out of memory: a request larger than the heap can ever hold"); }
// `size` and `count` times `each` bytes more, or the fatal error where that is more than a heap can hold
std::size_t size_with(std::size_t size, std::uint64_t count, std::size_t each)
{
    constexpr auto most = static_cast<std::size_t>(PTRDIFF_MAX);
    if (each != 0 && count > (most - size) / each) [[unlikely]]
        past_the_heap();
    return size + static_cast<std::size_t>(count) * each;
}
// t with `count` times r between its code points (snk_text_interleave)
str interleaved(const str& s, std::string_view r, std::int64_t count)
{
    const std::string_view t = s.view();
    const std::int64_t length = s.size().value(), times = (std::min)(count, length + 1);
    const std::size_t size = size_with(t.size(), static_cast<std::uint64_t>(times), r.size());
    return written(size, length + times * code_points(r),
                   [&](char* out) { snk_text_interleave(out, t.data(), t.size(), r.data(), r.size(), times); });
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
        past_the_heap();
    }
    const std::size_t size = rest + times * r.size();
    const std::int64_t length = whole.size().value() + n * (replacement.size().value() - old.size().value());
    if (size <= 1) {   // (an object of static storage)
        std::size_t kept = 0;   // the byte of t that is in no match, where r is empty
        for (std::int64_t k = 0; k < n && kept == (k < 32 ? first[k] : more[static_cast<std::size_t>(k - 32)]); ++k)
            kept += o.size();
        return str::of_object(new_str(size == 0 ? std::string_view() : rest == 0 ? r : t.substr(kept, 1)));
    }
    StrObject* const made = blank(size, length);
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

str detail::join_parts(const TextPart* parts, std::size_t n)
{
    const auto text = [](const TextPart& p) {
        if (p.size >= 0)
            return std::string_view(static_cast<const char*>(p.at), static_cast<std::size_t>(p.size));
        const auto* const o = static_cast<const StrObject*>(p.at);
        return o != nullptr ? std::string_view(o->data(), o->size) : std::string_view();
    };
    std::size_t size = 0;
    std::int64_t length = 0;
    for (std::size_t k = 0; k < n; ++k) {
        const std::string_view t = text(parts[k]);
        size += t.size();
        if (parts[k].size >= 0)
            length += code_points(t);
        else if (parts[k].at != nullptr)
            length += static_cast<const StrObject*>(parts[k].at)->points();
    }
    if (size <= 1) {   // (an object of static storage)
        for (std::size_t k = 0; k < n; ++k)
            if (const std::string_view t = text(parts[k]); !t.empty())
                return str::of_object(new_str(t));
        return str::of_object(new_str(std::string_view()));
    }
    StrObject* const o = blank(size, length);
    char* at = o->data();
    for (std::size_t k = 0; k < n; ++k) {
        const std::string_view t = text(parts[k]);
        copy_text(at, t.data(), t.size());
        at += t.size();
    }
    return str::of_object(o);
}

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
        o = blank(sizeof(StrObject) + held + offsets, had, s.size().value(), false);
        if (had != 0)
            std::memcpy(o->data(), old->data(), had);
    }
    char* at = o->data() + had;
    for (std::size_t k = 0; k < n; ++k) {
        if (!pieces[k].text.empty())   // (a piece may be s itself: its bytes are before `at`)
            std::memcpy(at, pieces[k].text.data(), pieces[k].text.size());
        at += pieces[k].text.size();
    }
    o->set_text(size, o->points() + longer);   // (and forgets the hash)
    if (!in_place && room != 0)   // no one else holds the old one
        snakehead::gc::release(old);
    room = held;
    return str::of_object(o);
}

void own::settle(const str& s)
{
    StrObject* const o = s.object();
    o->indexed = wants_index(o->size, o->points()) ? 1 : 0;
}

str::str(std::string text) : o_(new_str(text)) {}

str::str(Joined, const str& a, const str& b) : o_(joined(a, b)) {}

str::str(std::string_view text) : o_(new_str(text)) {}
Int digits_at(const str& s, const Int& at, const Int& count)
{
    const std::string_view whole = s.view();
    const bool ascii = s.size() == Int(static_cast<std::int64_t>(whole.size()));
    if (at < 0 || count < 0 || count > s.size() - at)
        return -1;
    const str own = ascii ? str() : s.slice(at, at + count);
    const std::string_view t = ascii ? whole.substr(static_cast<std::size_t>(at.value()), static_cast<std::size_t>(count.value())) : own.view();
    return snk_digits(t.data(), t.size());
}

str posix_normpath(const str& path)
{
    const std::string_view s = path.view();
    std::string out(s.size() + 1, '\0');
    out.resize(snk_posix_normpath(out.data(), s.data(), s.size()));
    return str(out);
}

str str::of_counted(std::string_view text, std::int64_t length) { return of_object(new_str(text, length)); }

std::string detail::address_text(const void* p)
{
    char text[24];
    const auto v = static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(p));
#if defined(_WIN32)   // (CPython writes the C library's %p, whose digits there are upper case and all of them)
    const std::size_t n = message(text, "0x", Hex{v, 2 * static_cast<int>(sizeof p)});
    snk_bytes_upper(text + 2, text + 2, n - 2);
#else
    const std::size_t n = message(text, "0x", Hex{v});
#endif
    return std::string(text, n);
}

void detail::raise_ord(std::int64_t length)
{
    char text[96];
    raise_kind(FaultKind::TypeError, text, message(text, "ord() expected a character, but string of length ", length, " found"));
}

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
    return of_object(new_str(t.substr(from, offset_after(*this, from, a, b) - from), b - a));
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
        return of_object(new_str(t.substr(from, offset_after(*this, from, r.start, r.start + r.count) - from), r.count));
    }
    if (all_ascii())
        return written(static_cast<std::size_t>(r.count), r.count, [&](char* out) {
            for (std::int64_t k = 0; k < r.count; ++k)   // (no place past the last: it may not fit)
                out[k] = t[static_cast<std::size_t>(r.start + k * r.step)];
        });
    const std::size_t from = offset_of(*this, r.start);
    return written(snk_text_step(nullptr, t.data(), t.size(), from, r.step, r.count), r.count,
                   [&](char* out) { snk_text_step(out, t.data(), t.size(), from, r.step, r.count); });
}

bool str::contains(const str& part) const { return find_in(view(), part.view()) != std::string_view::npos; }
bool str::startswith(const str& prefix) const { return view().starts_with(prefix.view()); }
bool str::endswith(const str& suffix) const { return view().ends_with(suffix.view()); }

Int str::find(const str& part) const
{
    const std::size_t at = find_in(view(), part.view());
    if (at == std::string_view::npos)
        return -1;
    return Int::fit(all_ascii() ? static_cast<std::int64_t>(at) : code_points(view().substr(0, at)));
}

Int str::count(const str& part) const
{
    const std::string_view t = view(), p = part.view();
    if (p.empty())
        return Int::fit(size().value() + 1);
    return Int::fit(count_in(t, p));
}

str str::replace(const str& old, const str& replacement) const
{
    if (old.view().empty())   // "ab".replace("", "-") is "-a-b-"
        return interleaved(*this, replacement.view(), INT64_MAX);
    return replaced(*this, old, replacement, INT64_MAX);
}

str str::strip() const { return part_of(*this, strip_view(view(), true, true)); }
str str::lstrip() const { return part_of(*this, strip_view(view(), true, false)); }
str str::rstrip() const { return part_of(*this, strip_view(view(), false, true)); }
str str::strip(const str& chars) const { return part_of(*this, strip_chars(view(), chars.view(), true, true)); }
str str::lstrip(const str& chars) const { return part_of(*this, strip_chars(view(), chars.view(), true, false)); }
str str::rstrip(const str& chars) const { return part_of(*this, strip_chars(view(), chars.view(), false, true)); }

list<str> str::split() const
{
    const std::string_view t = view();
    list<str> out;
    for (snk_range r = snk_text_word(t.data(), t.size(), 0); r.begin < t.size(); r = snk_text_word(t.data(), t.size(), r.end))
        out.append(part_of(*this, t.substr(r.begin, r.end - r.begin)));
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
            past_the_heap();
        size += part.view().size();
        length += part.size().value();
        ++n;
    }
    if (n == 0)
        return str(std::string_view());
    const std::string_view between = view();
    if (between.size() != 0 && static_cast<std::size_t>(n - 1) > (most - size) / between.size())
        past_the_heap();
    size += between.size() * static_cast<std::size_t>(n - 1);
    length += this->size().value() * (n - 1);
    StrObject* const o = blank(size, length);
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


void detail::raise_repeat(const str& s, std::int64_t times)
{
    if (repeat_overflows(s, times))
        raise_kind(FaultKind::OverflowError, "repeated string is too long");
    else
        raise_kind(FaultKind::MemoryError, "");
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
    fatal(Fatal::memory, "out of memory: a request larger than the heap can ever hold");
}

str repeat(const str& s, std::int64_t times)
{
    const std::string_view t = s.view();
    if (times <= 0 || t.empty())
        return str(std::string_view());
    const auto count = static_cast<std::uint64_t>(times);
    const std::size_t size = size_with(0, count, t.size());   // (first: it refuses what the length cannot hold)
    return written(size, s.size().value() * times,
                   [&](char* out) { snk_bytes_repeat(out, t.data(), t.size(), static_cast<std::size_t>(count)); });
}

// The quote that CPython's repr() of t has
static char quote_of(std::string_view t)
{
    return t.find('\'') != std::string_view::npos && t.find('"') == std::string_view::npos ? '"' : '\'';
}

void detail::put_repr(std::string& out, const str& s)
{
    const std::string_view t = s.view();
    const char quote = quote_of(t);
    out += quote;
    char piece[256];
    for (std::size_t at = 0; at < t.size();) {
        const snk_piece p = snk_text_repr(piece, sizeof piece, t.data(), t.size(), quote, at);
        out.append(piece, p.size);
        at = p.at;
    }
    out += quote;
}

str repr(const str& s)
{
    const std::string_view t = s.view();
    if (t.size() <= 128) {   // (its text is mostly one piece)
        const char quote = quote_of(t);
        char text[258];
        const snk_piece p = snk_text_repr(text + 1, 256, t.data(), t.size(), quote, 0);
        if (p.at >= t.size()) {
            text[0] = text[p.size + 1] = quote;
            return str(std::string_view(text, p.size + 2));
        }
    }
    std::string out;
    detail::put_repr(out, s);
    return str(std::move(out));
}

namespace detail {
str bytes_hex(std::string_view s)
{
    return written(s.size() * 2, static_cast<std::int64_t>(s.size() * 2), [&](char* out) { snk_bytes_hex(out, s.data(), s.size()); });
}

str decode_latin1(std::string_view s)
{
    if (snk_bytes_is_ascii(s.data(), s.size()))
        return str::of_counted(s, static_cast<std::int64_t>(s.size()));
    std::size_t two = 0;   // the bytes that are two in UTF-8
    for (const char c : s)
        two += static_cast<unsigned char>(c) >> 7;
    return written(s.size() + two, static_cast<std::int64_t>(s.size()),
                   [&](char* out) { (void)snk_utf8_from_latin1(out, s.data(), s.size()); });
}

std::vector<char32_t> code_points_of(const str& s) { return decode_all(s.view()); }
void append_code_point(std::string& out, char32_t c) { encode(c, out); }
}  // namespace detail

str chr_unchecked(std::int64_t code)
{
    std::string out;
    encode(static_cast<char32_t>(code), out);
    return str(std::move(out));
}

namespace detail {
std::int64_t hash_text(const str& s);   // (builtins.hpp)
}
// A dict's hash of a str. Of a long one that keeps its hash() it is that one, which is taken once (the first time in twice
// the time of the other); of any other, one that costs less than to take hash() of it. Equal strs agree in which.
std::uint64_t hash_key(const str& s)
{
    if constexpr (StrObject::keeps_hash)
        if (const StrObject* const o = s.object(); o != nullptr && o->size >= 32 && o->all_ascii())
            return static_cast<std::uint64_t>(detail::hash_text(s));
    const std::string_view t = s.view();
    return snk_hash_key_bytes(t.data(), t.size());
}

// -- ASCII helpers, padding, rfind, chars ---------------------------------------------------

namespace {

bool ascii_digit(char c) { return snk_ascii_is_digit(c); }
char to_lower(char c) { return snk_ascii_to_lower(c); }

// Room for `total` code points of padding, of at most 4 bytes: past what a str can hold false, with
// CPython's MemoryError pending, or the fatal error (SPEC.md 4.3's memory rule), before any is written
bool padding_fits(std::int64_t total, std::size_t unit)
{
    const std::uint64_t bytes = request_bytes(unit, static_cast<std::uint64_t>(total));
    return bytes <= detail::max_own_bytes || check_request(bytes, bytes);
}

}  // namespace

// -- case and class methods on any text (CPython's unicodeobject.c, with its tables) -------

namespace {

// s in another case, by the core
str mapped(const str& s, bool all_ascii, snk_case how)
{
    const std::string_view t = s.view();
    if (all_ascii)
        return written(t.size(), static_cast<std::int64_t>(t.size()), [&](char* out) { snk_text_map_ascii(out, t.data(), t.size(), how); });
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

}  // namespace

str str::upper() const { return mapped(*this, all_ascii(), SNK_CASE_UPPER); }
str str::lower() const { return mapped(*this, all_ascii(), SNK_CASE_LOWER); }
str str::casefold() const { return mapped(*this, all_ascii(), SNK_CASE_FOLD); }
// the first code point in title case, the rest lowered (CPython 3.8 and later)
str str::capitalize() const { return mapped(*this, all_ascii(), SNK_CASE_CAPITALIZE); }
// title case after an uncased code point, lowered after a cased one
str str::title() const { return mapped(*this, all_ascii(), SNK_CASE_TITLE); }
// uppercase code points lowered, lowercase ones uppercased, the others (titlecase too) kept
str str::swapcase() const { return mapped(*this, all_ascii(), SNK_CASE_SWAP); }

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
str str::padded(Int given, std::string_view fill, char how) const
{
    std::int64_t width;
    if (!detail::value_fits(given, width))
        return str();
    if (width <= size().value())
        return *this;
    const std::int64_t total = width - size().value();
    if (!padding_fits(total, fill.size()))
        return str();
    std::int64_t left = 0;
    if (how == '>')
        left = total;
    else if (how == '^')
        left = total / 2 + (total & width & 1);
    const std::string_view t = view();
    const std::size_t before = size_with(0, static_cast<std::uint64_t>(left), fill.size());
    return written(size_with(t.size(), static_cast<std::uint64_t>(total), fill.size()), width, [&](char* out) {
        snk_bytes_repeat(out, fill.data(), fill.size(), static_cast<std::size_t>(left));
        snk_bytes_copy(out + before, t.data(), t.size());
        snk_bytes_repeat(out + before + t.size(), fill.data(), fill.size(), static_cast<std::size_t>(total - left));
    });
}

// zeros after a leading sign
str str::zfill(Int given) const
{
    std::int64_t width;
    if (!detail::value_fits(given, width))
        return str();
    if (width <= size().value())
        return *this;
    const std::int64_t total = width - size().value();
    if (!padding_fits(total, 1))
        return str();
    const std::string_view t = view();
    const std::size_t sign = !t.empty() && (t[0] == '+' || t[0] == '-') ? 1 : 0;
    return written(size_with(t.size(), static_cast<std::uint64_t>(total), 1), width, [&](char* out) {
        snk_bytes_copy(out, t.data(), sign);
        snk_bytes_repeat(out + sign, "0", 1, static_cast<std::size_t>(total));
        snk_bytes_copy(out + sign + total, t.data() + sign, t.size() - sign);
    });
}

Int str::rfind(const str& part) const
{
    const auto at = rfind_in(view(), part.view());
    if (at == std::string_view::npos)
        return -1;
    return Int::fit(all_ascii() ? static_cast<std::int64_t>(at) : code_points(view().substr(0, at)));
}

Int str::find(const str& part, Bound start, Bound end) const
{
    const std::int64_t n = size().value();
    std::int64_t a, b;
    detail::adjust(start, end, n, a, b);
    if (a > n || b - a < part.size().value())
        return -1;
    const std::string_view t = view();
    const std::size_t from = offset_of(*this, a), to = offset_of(*this, b);
    const std::size_t at = find_in(t.substr(from, to - from), part.view());
    if (at == std::string_view::npos)
        return -1;
    // (an ASCII text's bytes are its code points)
    return Int::fit(a + (all_ascii() ? static_cast<std::int64_t>(at) : code_points(t.substr(from, at))));
}

Int str::rfind(const str& part, Bound start, Bound end) const
{
    const std::int64_t n = size().value();
    std::int64_t a, b;
    detail::adjust(start, end, n, a, b);
    if (a > n || b - a < part.size().value())
        return -1;
    const std::string_view t = view();
    const std::size_t from = offset_of(*this, a), to = offset_of(*this, b);
    const std::size_t at = rfind_in(t.substr(from, to - from), part.view());
    if (at == std::string_view::npos)
        return -1;
    // (an ASCII text's bytes are its code points)
    return Int::fit(a + (all_ascii() ? static_cast<std::int64_t>(at) : code_points(t.substr(from, at))));
}

Int str::count(const str& part, Bound start, Bound end) const
{
    const std::int64_t n = size().value();
    std::int64_t a, b;
    detail::adjust(start, end, n, a, b);
    if (a > n || b < a)
        return 0;
    if (part.view().empty())
        return Int::fit(b - a + 1);
    const std::string_view t = view();
    const std::size_t from = offset_of(*this, a), to = offset_of(*this, b);
    return Int::fit(count_in(t.substr(from, to - from), part.view()));
}

bool str::startswith(const str& prefix, Bound start, Bound end) const
{
    const std::int64_t n = size().value();
    std::int64_t a, b;
    detail::adjust(start, end, n, a, b);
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
    detail::adjust(start, end, n, a, b);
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
        return raise_kind(FaultKind::OverflowError, "Python int too large to convert to C int"), str();
    const std::string_view t = view();
    const auto tab = static_cast<std::int32_t>(tabsize.value());
    const snk_expanded e = snk_text_expand_tabs(nullptr, t.data(), t.size(), tab);
    return written(size_with(0, e.size, 1), e.length, [&](char* out) { snk_text_expand_tabs(out, t.data(), t.size(), tab); });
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

str str::replace(const str& old, const str& replacement, Int most) const
{
    std::int64_t count;
    if (!detail::value_fits(most, count))
        return str();
    if (count < 0)
        return replace(old, replacement);
    if (old.view().empty())   // "ab".replace("", "-", 2) is "-a-b"
        return interleaved(*this, replacement.view(), count);
    return replaced(*this, old, replacement, count);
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
    std::int64_t left;
    if (!detail::value_fits(maxsplit, left))
        return unfilled<list<str>>();
    if (left < 0)
        left = INT64_MAX;
    list<str> out;
    if (!from_right) {
        std::size_t from = 0;
        for (; left > 0; --left) {
            const std::size_t at = find_next(t, s, from);
            if (at == std::string_view::npos)
                break;
            out.append(part_of(*this, t.substr(from, at - from)));
            from = at + s.size();
        }
        out.append(part_of(*this, t.substr(from)));
        return out;
    }
    std::size_t to = t.size();
    for (; left > 0; --left) {
        const std::size_t at = rfind_in(t.substr(0, to), s);
        if (at == std::string_view::npos)
            break;
        out.append(part_of(*this, t.substr(at + s.size(), to - at - s.size())));
        to = at;
    }
    out.append(part_of(*this, t.substr(0, to)));
    out.reverse();
    return out;
}

list<str> str::split_whitespace(Int maxsplit, bool from_right) const
{
    const std::string_view t = view();
    std::int64_t left;
    if (!detail::value_fits(maxsplit, left))
        return unfilled<list<str>>();
    if (left < 0)
        left = INT64_MAX;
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
    for (std::size_t at = 0; at < t.size();) {
        const snk_line line = snk_text_line(t.data(), t.size(), at);
        out.append(part_of(*this, t.substr(at, (keepends ? line.next : line.end) - at)));
        at = line.next;
    }
    return out;
}

str str::char_at_byte(std::size_t& at) const
{
    const std::string_view t = view();
    const std::size_t start = at;
    decode(t, at);
    return of_object(new_str(t.substr(start, at - start), 1));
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

// (snakehead/core/number.hpp) reads a spec: a width or precision above sys.maxsize, which only one made as
// the program runs has, is CPython's ValueError (get_integer): then false, the error pending.
bool read_spec(snk_spec& p, std::string_view s, char aligned = '>')
{
    p = snk_spec_read(s.data(), s.size(), aligned);
    if (p.status == SNK_OK) [[likely]]
        return true;
    raise_kind(FaultKind::ValueError, "Too many decimal digits in format string");
    return false;
}
// Whether a str can hold the width (padding_fits)
bool width_fits(const snk_spec& p) { return p.width <= 0 || padding_fits(p.width, p.fill_size > 0 ? p.fill_size : 1); }

// Room for a text of a size known first: the stack's, or a block for a long one.
class Room {
public:
    Room() = default;
    Room(const Room&) = delete;
    Room& operator=(const Room&) = delete;
    ~Room() { std::free(there_); }
    char* of(std::size_t n)
    {
        if (n <= sizeof here_)
            return here_;
        there_ = static_cast<char*>(std::malloc(n));
        if (there_ == nullptr)
            past_the_heap();
        return there_;
    }

private:
    char here_[200];
    char* there_ = nullptr;
};

// A sign (with a prefix) and a body of n code points together, padded to the width as the spec says
str padded(const snk_spec& p, std::string_view spec_text, std::string_view sign, std::string_view body, std::int64_t n)
{
    const snk_padding pad = snk_pad(p.width, p.align, n);
    if (p.width <= n && sign.empty())
        return str::of_object(new_str(body, n));
    const std::string_view fill = p.fill_size > 0 ? spec_text.substr(0, p.fill_size) : std::string_view(&p.fill, 1);
    const std::int64_t length = (std::max)(p.width, n);
    return written(size_with(sign.size() + body.size(), static_cast<std::uint64_t>(length - n), fill.size()), length, [&](char* at) {
        const auto put = [&at](std::string_view t) {
            snk_bytes_copy(at, t.data(), t.size());
            at += t.size();
        };
        const auto put_fills = [&at, fill](std::int64_t k) {
            snk_bytes_repeat(at, fill.data(), fill.size(), static_cast<std::size_t>(k));
            at += static_cast<std::size_t>(k) * fill.size();
        };
        put_fills(pad.before);
        put(sign);
        put_fills(pad.inside);
        put(body);
        put_fills(pad.after);
    });
}

// The digits of an integer part grouped as the spec says, and the rest after them, padded; zeros that pad
// them are grouped too. All of it is ASCII.
str grouped(const snk_spec& p, std::string_view spec_text, std::string_view sign, std::string_view digits, std::string_view rest, int every)
{
    std::int64_t width = 0;
    if (p.group && p.align == '=' && p.width > 0 && (p.fill_size == 0 ? p.fill == '0' : spec_text.substr(0, p.fill_size) == "0"))
        width = p.width - static_cast<std::int64_t>(sign.size() + rest.size());
    const auto n = static_cast<std::int64_t>(digits.size());
    const std::int64_t shown = snk_group_digits(n, every, width);
    const auto size = static_cast<std::uint64_t>(p.group ? snk_group_size(shown, every) : n);
    const auto put = [&](char* out) {
        if (p.group)
            snk_group(out, digits.data(), n, p.group, every, shown);
        else
            snk_bytes_copy(out, digits.data(), digits.size());
        snk_bytes_copy(out + size, rest.data(), rest.size());
    };
    if (width > 0)   // the zeros fill the width
        return written(size_with(sign.size() + rest.size(), size, 1), static_cast<std::int64_t>(sign.size() + size + rest.size()), [&](char* out) {
            snk_bytes_copy(out, sign.data(), sign.size());
            put(out + sign.size());
        });
    Room room;
    char* const out = room.of(static_cast<std::size_t>(size) + rest.size());
    put(out);
    const std::string_view body(out, static_cast<std::size_t>(size) + rest.size());
    return padded(p, spec_text, sign, body, static_cast<std::int64_t>(sign.size() + body.size()));
}

std::string_view sign_of(const snk_spec& p, bool negative)
{
    if (negative)
        return "-";
    return p.sign == '+' ? "+" : (p.sign == ' ' ? " " : "");
}

}  // namespace

str format_float(double v, std::string_view spec_text)
{
    snk_spec p;
    if (!read_spec(p, spec_text))
        return str();
    if (p.precision > std::numeric_limits<int>::max())
        return raise_kind(FaultKind::ValueError, "precision too big"), str();
    if (!width_fits(p))
        return str();
    bool negative = std::signbit(v) && !std::isnan(v);
    const bool percent = p.type == '%';
    const double a = percent ? std::fabs(v) * 100.0 : std::fabs(v);
    const bool finite = std::isfinite(a);
    Room room;
    std::string_view body;
    if (!finite) {
        body = std::isnan(a) ? (percent ? "nan%" : "nan") : (percent ? "inf%" : "inf");
        if (p.type == 'E' || p.type == 'F' || p.type == 'G')
            body = std::isnan(a) ? "NAN" : "INF";
    } else {
        // 'n' is 'g' (the C locale's), '%' an 'f' with its sign after it
        const char type = percent ? 'f' : p.type == 'n' ? 'g' : to_lower(p.type);
        const bool typed = type == 'e' || type == 'f' || type == 'g';
        const snk_float_form form{typed ? type : '\0', p.alt, static_cast<std::int32_t>(typed && p.precision < 0 ? 6 : p.precision)};
        char* const out = room.of(snk_float_text_room(a, form) + 1);
        std::size_t n = snk_float_text(out, a, form);
        if (percent)
            out[n++] = '%';
        if (p.type == 'E' || p.type == 'G')
            snk_bytes_upper(out, out, n);
        body = std::string_view(out, n);
        // z: a negative value that rounds to zero loses its sign
        if (p.no_neg_0 && negative && body.substr(0, body.find_first_of("eE")).find_first_not_of("0.%") == std::string_view::npos)
            negative = false;
    }
    const std::string_view sign = sign_of(p, negative);
    if ((p.group || p.fraction_group) && finite) {   // the integer part's digits, and the fraction's
        const std::size_t end = (std::min)(body.find_first_of(".eE%"), body.size());
        std::string_view rest = body.substr(end);
        Room more;
        if (p.fraction_group && !rest.empty() && rest[0] == '.') {
            char* const out = more.of(rest.size() + rest.size() / 3);
            rest = std::string_view(out, snk_group_fraction(out, rest.data(), rest.size(), p.fraction_group));
        }
        return grouped(p, spec_text, sign, body.substr(0, end), rest, 3);
    }
    return padded(p, spec_text, sign, body, static_cast<std::int64_t>(sign.size() + body.size()));
}

// As the compiler builds a written-out % conversion's spec (Format_parse.percent).
str percent_spec(const str& flags, const str& conversion, const str& type, Int width, bool has_precision, Int precision)
{
    const std::string_view f = flags.view();
    bool minus = f.find('-') != std::string_view::npos;
    const bool plus = f.find('+') != std::string_view::npos, space = f.find(' ') != std::string_view::npos;
    const bool alt = f.find('#') != std::string_view::npos, zero = f.find('0') != std::string_view::npos;
    const char c = conversion.view()[0];
    std::int64_t w;
    if (!detail::value_fits(width, w))
        return str();
    if (w < 0) {
        minus = true;
        w = w == std::numeric_limits<std::int64_t>::min() ? 0 : -w;
    }
    if (precision.clamped() > INT32_MAX || precision.clamped() < INT32_MIN) [[unlikely]]   // CPython's precision is a C int
        return raise_kind(FaultKind::OverflowError, "Python int too large to convert to C int"), str();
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

int spec_base(const snk_spec& p) { return p.type == 'x' || p.type == 'X' ? 16 : p.type == 'o' ? 8 : p.type == 'b' ? 2 : 10; }

// An integer's digits in the spec's base laid out: sign, prefix, grouping, padding
str format_digits(const snk_spec& p, std::string_view spec_text, bool negative, std::string_view digits)
{
    const int base = spec_base(p);
    char front[3];   // the sign and the prefix
    std::size_t n = sign_of(p, negative).copy(front, 1);
    if (p.alt && base != 10) {
        front[n++] = '0';
        front[n++] = p.type;
    }
    const std::string_view sign(front, n);
    if (p.group)
        return grouped(p, spec_text, sign, digits, "", base == 10 ? 3 : 4);
    return padded(p, spec_text, sign, digits, static_cast<std::int64_t>(n + digits.size()));
}

// The same of a magnitude of 64 bits
str format_magnitude(const snk_spec& p, std::string_view spec_text, bool negative, std::uint64_t m)
{
    if (!width_fits(p))
        return str();
    char digits[64];
    const int base = spec_base(p);
    if (base == 10)
        return format_digits(p, spec_text, negative, std::string_view(digits, snk_u64_text(digits, m)));
    const int bits = base == 16 ? 4 : base == 8 ? 3 : 1;
    const char* const names = p.type == 'X' ? "0123456789ABCDEF" : "0123456789abcdef";
    std::size_t at = sizeof digits;
    do {
        digits[--at] = names[m & static_cast<std::uint64_t>(base - 1)];
        m >>= bits;
    } while (m != 0);
    return format_digits(p, spec_text, negative, std::string_view(digits + at, sizeof digits - at));
}

}   // namespace

str format_int(Int v, std::string_view spec_text)
{
    if (spec_text.size() == 2 && spec_text[0] == '#' && (spec_text[1] == 'x' || spec_text[1] == 'b' || spec_text[1] == 'o') && v.is_small()) {   // hex(), bin(), oct()
        const std::int64_t i = v.value();
        char text[67];
        return str(std::string_view(text, snk_radix_text(text, i < 0 ? 0 - static_cast<std::uint64_t>(i) : static_cast<std::uint64_t>(i), i < 0, spec_text[1])));
    }
    snk_spec p;
    if (!read_spec(p, spec_text))
        return str();
    switch (p.type) {
    case 'e': case 'E': case 'f': case 'F': case 'g': case 'G': case '%':
        if (double d; to_float(v, d))   // CPython takes float(v)
            return format_float(d, spec_text);
        return str();
    case 'c':
        if (v.clamped() != v)   // (CPython reads a C long)
            return raise_kind(FaultKind::OverflowError, "Python int too large to convert to C long"), str();
        if (v < 0 || v > 0x10FFFF)
            return raise_kind(FaultKind::OverflowError, "%c arg not in range(0x110000)"), str();
        if (!width_fits(p))
            return str();
        return padded(p, spec_text, "", chr_unchecked(v.value()).view(), 1);
    default:
        break;
    }
#if SNAKEHEAD_BIGINT
    if (!v.is_small()) {
        const bool negative = v.sign() < 0;
        const Int m = negative ? -v : v;
        const int base = spec_base(p);
        if (!width_fits(p))
            return str();
        std::string digits = base == 10 ? bigint::to_decimal(m.word()) : bigint::to_base(m.word(), base, false);
        if (raised())   // (past 4300 digits: as to_text(Int))
            return str();
        if (p.type == 'X')
            for (char& c : digits)
                c = static_cast<char>(std::toupper(static_cast<unsigned char>(c)));
        return format_digits(p, spec_text, negative, digits);
    }
#endif
    const bool negative = v.value() < 0;
    return format_magnitude(p, spec_text, negative,
                            negative ? std::uint64_t(0) - static_cast<std::uint64_t>(v.value()) : static_cast<std::uint64_t>(v.value()));
}

str format_u64(std::uint64_t v, std::string_view spec_text)
{
    snk_spec p;
    if (!read_spec(p, spec_text))
        return str();
    switch (p.type) {
    case 'e': case 'E': case 'f': case 'F': case 'g': case 'G': case '%':
        return format_float(static_cast<double>(v), spec_text);
    case 'c':
        return format_int(Int(widen_u64(v)), spec_text);   // a code point is far below 2**31
    default:
        break;
    }
    return format_magnitude(p, spec_text, false, v);
}

str format_i64(std::int64_t v, std::string_view spec_text)
{
    if (detail::word_holds(v))
        return format_int(Int(v), spec_text);
    snk_spec p;
    if (!read_spec(p, spec_text))
        return str();
    switch (p.type) {
    case 'e': case 'E': case 'f': case 'F': case 'g': case 'G': case '%':
        return format_float(static_cast<double>(v), spec_text);
    case 'c':
        return format_int(Int(-1), spec_text);   // (no code point: its OverflowError)
    default:
        break;
    }
    return format_magnitude(p, spec_text, v < 0, v < 0 ? std::uint64_t(0) - static_cast<std::uint64_t>(v) : static_cast<std::uint64_t>(v));
}

str format_int(Int v, const char* spec) { return format_int(v, std::string_view(spec)); }
str format_i64(std::int64_t v, const char* spec) { return format_i64(v, std::string_view(spec)); }
str format_u64(std::uint64_t v, const char* spec) { return format_u64(v, std::string_view(spec)); }
str format_float(double v, const char* spec) { return format_float(v, std::string_view(spec)); }
str format_str(const str& s, const char* spec) { return format_str(s, std::string_view(spec)); }
str format_bool(bool v, const char* spec) { return format_bool(v, std::string_view(spec)); }

str format_str(const str& s, std::string_view spec_text)
{
    snk_spec p;
    if (!read_spec(p, spec_text, '<') || !width_fits(p))
        return str();
    const str body = p.precision >= 0 ? s.slice(0, p.precision) : s;
    return padded(p, spec_text, "", body.view(), body.size().value());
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
        return std::string(hex, detail::message(hex, "\\x", detail::Hex{c}));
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
    snk_parsed_float r = snk_text_parse_float(text.data(), text.size());
    if (r.status != SNK_OK && !all_ascii(text)) {   // (a text of ASCII digits, and any whitespace, is read as it is)
        const std::string ascii = ascii_digits(text);
        r = snk_text_parse_float(ascii.data(), ascii.size());
    }
    out = r.value;
    return r.status == SNK_OK;
}

}  // namespace detail

// The module re's places (snakehead/re.hpp): between a str's code points and its bytes.
namespace re {

std::int64_t offset_of_index(const str& s, std::int64_t index)
{
    const StrObject* o = s.object();
    if (o == nullptr || o->all_ascii())
        return index;
    if (index >= o->points())
        return static_cast<std::int64_t>(o->size);
    return static_cast<std::int64_t>(offset_of(s, index));
}

std::int64_t index_of_offset(const str& s, std::int64_t offset)
{
    StrObject* o = s.object();
    if (o == nullptr || o->all_ascii())
        return offset;
    std::int64_t low = 0;   // the largest k whose code point k * index_step is not past the offset
    std::size_t from = 0;
    if (o->indexed) {
        for (std::int64_t high = o->points() / index_step; low < high;) {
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
    return snakehead::part_of(s, t.substr(static_cast<std::size_t>(a), static_cast<std::size_t>(b - a)));
}

// The place a name begins to be looked for at: of every byte of it, and quick (a table here has a limit to the looks)
static std::uint64_t name_hash(std::string_view text)
{
    constexpr std::uint64_t k = 0x9E3779B97F4A7C15;
    std::uint64_t h = text.size() * k;
    const auto take = [&](std::uint64_t w) { h = (h ^ w) * k, h ^= h >> 29; };
    std::size_t i = 0;
    for (; i + 8 <= text.size(); i += 8) {
        std::uint64_t w;
        std::memcpy(&w, text.data() + i, 8);
        take(w);
    }
    std::uint64_t w = 0;
    for (; i < text.size(); i++)
        w = w << 8 | static_cast<unsigned char>(text[i]);
    take(w);
    return h >> 16;
}

// (of the VM's list[str] too, whose items are the objects)
template <class T>
str held_name(const list<T>& names, std::int64_t i)
{
    if constexpr (std::is_same_v<T, str>)
        return names[Int(i)];
    else
        return str::of_object(static_cast<StrObject*>(names[Int(i)]));
}
template <class T>
T name_item(const str& x)
{
    if constexpr (std::is_same_v<T, str>)
        return x;
    else
        return x.object();
}
template <class T>
std::int64_t place_in(const str& s, std::int64_t a, std::int64_t b, const list<T>& shared)
{
    const std::string_view text = s.view().substr(static_cast<std::size_t>(a), static_cast<std::size_t>(b - a));
    if (text.empty() || text.size() > 64)
        return -1;
    const auto start = static_cast<std::int64_t>(name_hash(text));
    const std::int64_t n = shared.size().value();
    for (std::int64_t k = 0; k < 8; k++) {
        const std::int64_t at = (start + k) & (n - 1);
        const str before = held_name(shared, at);
        if (before.view() == text)
            return at;
        if (before.view().empty()) {
            shared.set(Int(at), name_item<T>(snakehead::part_of(s, text)));
            return at;
        }
    }
    return -1;
}

template <class T>
str name_in(const str& s, std::int64_t a, std::int64_t b, const list<T>& names, std::int64_t largest)
{
    const auto held = [&](std::int64_t i) { return held_name(names, i); };
    const std::string_view text = s.view().substr(static_cast<std::size_t>(a), static_cast<std::size_t>(b - a));
    const auto start = static_cast<std::int64_t>(name_hash(text));
    for (;;) {
        // (as large as it may be, the table is looked through further, and a name that finds no place there is not kept: names
        // chosen to have one place each cost no more than so many looks)
        const std::int64_t n = names.size().value(), most = (std::min)(n, std::int64_t{n < largest ? 8 : 64});
        for (std::int64_t k = 0; k < most; k++) {
            const std::int64_t at = (start + k) & (n - 1);
            const str before = held(at);
            if (before.view() == text)
                return before;
            if (before.view().empty()) {
                const str made = text.size() == s.view().size() ? s : snakehead::part_of(s, text);   // (a name put at its place again: itself)
                names.set(Int(at), name_item<T>(made));
                return made;
            }
        }
        if (n >= largest)
            return snakehead::part_of(s, text);
        // no room near its place: twice the places, each name put at its own again
        std::vector<str> all;
        for (std::int64_t k = 0; k < n; k++) {
            all.push_back(held(k));
            names.set(Int(k), name_item<T>(str("")));
        }
        for (std::int64_t k = 0; k < n; k++)
            names.append(name_item<T>(str("")));
        for (const str& name : all)
            if (!name.view().empty())
                (void)name_in(name, 0, static_cast<std::int64_t>(name.view().size()), names, largest);
    }
}
str json_name(const str& s, std::int64_t a, std::int64_t b, const list<str>& names) { return name_in(s, a, b, names, static_cast<std::int64_t>(s.view().size() / 2)); }
str json_name(const str& s, std::int64_t a, std::int64_t b, const list<Object*>& names) { return name_in(s, a, b, names, static_cast<std::int64_t>(s.view().size() / 2)); }

std::int64_t json_place(const str& s, std::int64_t a, std::int64_t b, const list<str>& shared) { return place_in(s, a, b, shared); }
std::int64_t json_place(const str& s, std::int64_t a, std::int64_t b, const list<Object*>& shared) { return place_in(s, a, b, shared); }

std::int64_t json_plain_end(const str& s, std::int64_t at, bool controls)
{
    const std::string_view t = s.view();
    const char* const p = t.data();
    const std::size_t n = t.size();
    std::size_t i = static_cast<std::size_t>(at);
    const auto ends = [&](unsigned char c) { return c == '"' || c == '\\' || (controls && c < 0x20); };
    // eight bytes at a time: the high bit of a byte of `found` is set where it may be one that ends the run (a byte
    // above the first that does may be marked wrongly, by the borrow)
    constexpr std::uint64_t ones = 0x0101010101010101, highs = 0x8080808080808080;
    const std::uint64_t below = controls ? ones * 0x20 : 0;
    for (; i + 8 <= n; i += 8) {
        std::uint64_t w;
        std::memcpy(&w, p + i, 8);
        const std::uint64_t quote = w ^ (ones * '"'), slash = w ^ (ones * '\\');
        const std::uint64_t found = ((quote - ones) & ~quote) | ((slash - ones) & ~slash) | ((w - below) & ~w);
        if ((found & highs) != 0) {
            if constexpr (std::endian::native == std::endian::little)   // (the first marked is one that ends it)
                return static_cast<std::int64_t>(i + static_cast<std::size_t>(std::countr_zero(found & highs)) / 8);
            break;
        }
    }
    for (; i < n; i++)
        if (ends(static_cast<unsigned char>(p[i])))
            break;
    return static_cast<std::int64_t>(i);
}

bool xml_plain(const str& s, bool attribute)
{
    // a bit for each byte below 64 that needs an escape
    constexpr std::uint64_t text = 1ull << '&' | 1ull << '<' | 1ull << '>', more = text | 1ull << '"' | 1ull << '\t' | 1ull << '\n' | 1ull << '\r';
    const std::uint64_t set = attribute ? more : text;
    for (const char c : s.view())
        if (const auto b = static_cast<unsigned char>(c); b < 64 && (set >> b & 1) != 0)
            return false;
    return true;
}
static ByteView bytes_of(std::string_view t) { return {reinterpret_cast<const unsigned char*>(t.data()), t.size()}; }
void json_put(const bytearray& out, const str& s) { out.extend(bytes_of(s.view())); }
void json_quote(const bytearray& out, const str& s, bool ascii)
{
    const std::string_view t = s.view();
    const bool narrow = s.size().value() == static_cast<std::int64_t>(t.size());
    if (static_cast<std::size_t>(json_plain_end(s, 0, true)) == t.size() && (!ascii || (narrow && t.find('\x7f') == std::string_view::npos))) {
        char room[128];
        if (t.size() + 2 <= sizeof room) {
            room[0] = '"';
            std::memcpy(room + 1, t.data(), t.size());
            room[t.size() + 1] = '"';
            return out.extend(bytes_of(std::string_view(room, t.size() + 2)));
        }
        out.extend(bytes_of("\""));
        out.extend(bytes_of(t));
        return out.extend(bytes_of("\""));
    }
    constexpr const char* hex = "0123456789abcdef";
    std::string text = "\"";
    const auto escape = [&](std::uint32_t c) {
        text += "\\u";
        for (int k = 12; k >= 0; k -= 4)
            text += hex[c >> k & 15];
    };
    for (std::size_t i = 0; i < t.size();) {
        const auto b = static_cast<unsigned char>(t[i]);
        if (b < 0x80) {
            i++;
            const char* const at = std::strchr("\"\"\\\\\nn\rr\tt\ff\bb", b);   // (each before the letter of its escape)
            if (b == '"' || b == '\\' || (b < 0x20 && b != 0 && at != nullptr))
                (text += '\\') += at[1];
            else if (b < 0x20 || (ascii && b == 0x7f))
                escape(b);
            else
                text += static_cast<char>(b);
            continue;
        }
        const std::size_t n = b < 0xE0 ? 2 : b < 0xF0 ? 3 : 4;
        if (!ascii) {
            text.append(t, i, n);
        } else {
            std::uint32_t c = b & (0xFFu >> (n + 1));
            for (std::size_t k = 1; k < n; k++)
                c = c << 6 | (static_cast<unsigned char>(t[i + k]) & 0x3F);
            if (c >= 0x10000) {
                escape(0xD800 | (c - 0x10000) >> 10);
                c = 0xDC00 | ((c - 0x10000) & 0x3FF);
            }
            escape(c);
        }
        i += n;
    }
    text += '"';
    out.extend(bytes_of(text));
}
str json_text(const bytearray& out) { return str(out.view()); }

}  // namespace re

}  // namespace snakehead
