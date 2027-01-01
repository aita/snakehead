// SPDX-License-Identifier: MIT
// snakehead::str and text output: str's methods, print(), repr in Python's spelling,
// f-string pieces. A str is immutable UTF-8 in a heap object, which also keeps
// its length in code points: indexes and lengths are in code points, as in
// Python, and a string that is all ASCII is indexed directly.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <array>
#include <cstdint>
#include <cstring>
#include <optional>
#include <string>
#include <string_view>
#include <tuple>
#include <utility>
#include <variant>
#include <vector>
#endif

#include "core.hpp"
#include "list.hpp"

SNAKEHEAD_EXPORT namespace snakehead {

// One heap object, immutable: the header, then the UTF-8 bytes and a NUL (a host may pass
// them to a C API). No destructor and no finalizer. Text that is not all ASCII and at least
// 2 * index_step code points long is `indexed`: after the NUL, 4-aligned, come length /
// index_step 32-bit byte offsets, of code points index_step, 2 * index_step ..., each 0 until an
// index first needs it (str.cpp, offset_of), so that s[i] does not count from the start.
struct StrObject : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    // (size first: on a 32-bit target it takes the 4 bytes the 8-aligned header leaves after
    // its type pointer, and the header is 16 bytes where it was 24; docs/design/microcontroller.md,
    // open point 2)
#if UINTPTR_MAX > 0xFFFFFFFF
    // One that is all ASCII has as many code points as bytes, so the word of its length keeps its hash
    // instead, once something asked for it (0: not known). A str of other text is hashed each
    // time. No str of such a target is in read-only memory. (A 32-bit one has none kept: a board's may be there, and
    // the size has no bit to give.)
    static constexpr bool keeps_hash = true;
    std::size_t size : sizeof(std::size_t) * 8 - 2 = 0;   // in bytes
    std::size_t indexed : 1 = 0;                          // the offsets follow the text
    std::size_t wide : 1 = 0;                             // not all ASCII

    inline constexpr std::int64_t points() const { return wide == 0 ? static_cast<std::int64_t>(size) : word_; }
    inline constexpr bool all_ascii() const { return wide == 0; }
    inline constexpr void set_text(std::size_t n, std::int64_t points, bool index = false)
    {
        const bool other = points != static_cast<std::int64_t>(n);
        size = n;
        indexed = index ? 1 : 0;
        wide = other ? 1 : 0;
        word_ = other ? points : 0;
    }
    // hash(s), or 0 where it is not known (or is 0). Any thread may find it, and all find the same.
#if defined(SNAKEHEAD_THREADS)
    SNAKEHEAD_INLINE std::int64_t kept_hash() const { return wide == 0 ? detail::word_ref(const_cast<std::int64_t&>(word_)).load(std::memory_order_relaxed) : 0; }
    inline void keep_hash(std::int64_t h)
    {
        if (wide == 0)
            detail::word_ref(word_).store(h, std::memory_order_relaxed);
    }
#else
    SNAKEHEAD_INLINE std::int64_t kept_hash() const { return wide == 0 ? word_ : 0; }
    inline void keep_hash(std::int64_t h) { word_ = wide == 0 ? h : word_; }
#endif
#else
    static constexpr bool keeps_hash = false;
    std::size_t size : sizeof(std::size_t) * 8 - 1 = 0;   // in bytes
    std::size_t indexed : 1 = 0;                          // the offsets follow the text

    inline constexpr std::int64_t points() const { return word_; }
    inline constexpr bool all_ascii() const { return word_ == static_cast<std::int64_t>(size); }
    inline constexpr void set_text(std::size_t n, std::int64_t points, bool index = false)
    {
        size = n;
        indexed = index ? 1 : 0;
        word_ = points;
    }
    inline std::int64_t kept_hash() const { return 0; }
    inline void keep_hash(std::int64_t) {}
#endif
    // The code points between two kept offsets: what an index walks at most. A board keeps fewer, for its memory.
#if defined(SNAKEHEAD_MCU)
    static constexpr std::int64_t index_step = 64;
#else
    static constexpr std::int64_t index_step = 16;
#endif

    StrObject() = default;
    // one in static storage (the one-character strs, str.cpp)
    inline constexpr StrObject(const GcType* type, std::size_t n) noexcept
        : Object(type), size(n), indexed(0), word_(keeps_hash ? 0 : static_cast<std::int64_t>(n)) {}
    inline const char* data() const { return reinterpret_cast<const char*>(this + 1); }
    inline char* data() { return reinterpret_cast<char*>(this + 1); }

private:
    std::int64_t word_ = 0;   // the code points; of an all-ASCII one, its hash
};

namespace detail {
// The strs of one ASCII character, by its code, and the empty one after them, in static storage: made
// once, whatever makes them (s[i], for c in s, chr(), a literal). Written only where a str keeps its hash.
struct ShortStr {
    StrObject o;
    char text[8];
};
static_assert(sizeof(ShortStr) == sizeof(StrObject) + 8);   // the text right after the header
constexpr std::size_t empty_str = 128;
using ShortStrs = std::array<ShortStr, empty_str + 1>;
extern std::conditional_t<StrObject::keeps_hash, ShortStrs, const ShortStrs> short_strs;
SNAKEHEAD_INLINE StrObject* short_str(std::size_t c) { return const_cast<StrObject*>(&short_strs[c].o); }

template <class R>
SNAKEHEAD_RAISES SNAKEHEAD_COLD SNAKEHEAD_NOINLINE R no_separator()
{
    raise_kind(FaultKind::ValueError, "empty separator");
    return unfilled<R>();
}
}  // namespace detail

struct str_each;

class str {
public:
    inline constexpr str() : o_(nullptr) {}
    // Assigned only as a variable, never as a temporary: a container gives an element as a
    // value, and xs[i] = v on it would store nothing (set() stores; SPEC.md 5.3 T7).
    str(const str&) = default;
    str(str&&) = default;
    str& operator=(const str&) & = default;
    str& operator=(str&&) & = default;
    str& operator=(const str&) && = delete;
    str& operator=(str&&) && = delete;
    // A C string; one written as a literal (an array of const char) makes its object once.
    template <class P>
        requires(std::is_same_v<P, const char*> || std::is_same_v<P, char*>)
    str(P text) : str(std::string_view(text)) {}
    template <std::size_t N>
    str(const char (&text)[N])
    {
        if constexpr (N <= 2) {
            if (const auto c = static_cast<unsigned char>(text[0]); c < 0x80) [[likely]] {
                o_ = detail::short_str(N == 1 || c == 0 ? detail::empty_str : c);
                return;
            }
        }
        *this = of_literal(text, N - 1);
    }
    // Explicit, so that std::string arithmetic inside the runtime never turns into
    // str arithmetic; a C string literal converts implicitly, as generated code needs.
    explicit str(std::string text);
    explicit str(std::string_view text);   // the host boundary: UTF-8 with a length
    // The str of a C string in an array of n + 1 chars. Where it fills the array (a literal does)
    // the object is made once for the array's address, outside the heap, and found
    // again by that address; its bytes are compared, so an array that changes is only slower.
    static str of_literal(const char* text, std::size_t n);
    // The str of valid UTF-8 whose code points are counted already
    static str of_counted(std::string_view text, std::int64_t length);
    std::string text() const;   // a copy (the bytes are view())
    std::string_view view() const;

    inline Int size() const { return Int::of_size(o_ != nullptr ? static_cast<std::size_t>(o_->points()) : 0); }   // in code points

    // s[i]: the code point at i as a str; negative indexes; IndexError past either end
    SNAKEHEAD_INLINE str operator[](Int index) const { return unchecked(place(index)); }
    str unchecked(std::int64_t i) const;
    // The code point itself, where s[i] is only compared: s[i] == "(" makes no str
    // (as list's item(); and the code point alone, for a comparison)
    template <class I>
    SNAKEHEAD_INLINE bool item(I index, str& out) const
    {
        std::int64_t i;
        if (!find_place(index, i)) [[unlikely]]
            return false;
        out = unchecked(i);
        return true;
    }
    template <class I>
    SNAKEHEAD_INLINE bool code(I index, char32_t& out) const
    {
        std::int64_t i;
        if (!find_place(index, i)) [[unlikely]]
            return false;
        out = code_unchecked(i);
        return true;
    }
    SNAKEHEAD_INLINE char32_t code_at(Int index) const { return code_unchecked(place(index)); }
    SNAKEHEAD_INLINE char32_t code_unchecked(std::int64_t i) const
    {
        if (all_ascii())
            return static_cast<unsigned char>(o_->data()[i]);
        return code_past_ascii(i);
    }

    // s[start:stop], clamped as Python does (the compiler passes 0 and len(s) for
    // omitted bounds)
    str slice(Int start, Int stop) const;
    // s[start:stop:step] in code points; an omitted bound is nullptr, a zero step a ValueError
    SNAKEHEAD_INLINE str slice(Bound start, Bound stop, Int step) const
    {
        return step_ok(step) ? slice_stepped(start, stop, step) : str();
    }
    str slice_stepped(Bound start, Bound stop, Int step) const;

    bool contains(const str& part) const;   // part in s
    bool startswith(const str& prefix) const;
    bool endswith(const str& suffix) const;
    Int find(const str& part) const;         // in code points; -1 when absent
    Int count(const str& part) const;
    str replace(const str& old, const str& replacement) const;

    // Without an argument, Python's whitespace (str.isspace); with one, those characters.
    str strip() const;
    str lstrip() const;
    str rstrip() const;
    str strip(const str& chars) const;
    str lstrip(const str& chars) const;
    str rstrip(const str& chars) const;

    list<str> split() const;   // on runs of whitespace, no empty parts
    SNAKEHEAD_INLINE list<str> split(const str& separator) const
    {
        if (separator.view().empty()) [[unlikely]]
            return detail::no_separator<list<str>>();
        return split_on(separator);
    }
    list<str> split_on(const str& separator) const;
    str join(const list<str>& parts) const;   // separator.join(parts)

    // Case and class methods with CPython's results on any text: full case mappings (special
    // casings: 'ß'.upper() == 'SS') and the final sigma rule wherever CPython lowers a
    // character, from Unicode tables generated from CPython 3.14 (runtime/src/core_unicode.cpp,
    // tools/unicode_tables.py). The names of the predicates end in _: the C library may define
    // isascii and the like as macros.
    str upper() const;
    str lower() const;
    str capitalize() const;
    str title() const;
    str swapcase() const;
    str casefold() const;
    bool isdigit_() const;
    bool isdecimal_() const;
    bool isnumeric_() const;
    bool isalpha_() const;
    bool isalnum_() const;
    bool isupper_() const;
    bool islower_() const;
    bool istitle_() const;
    bool isprintable_() const;
    bool isidentifier_() const;
    bool isspace_() const;
    bool isascii_() const;

    // Padding to a width in code points; a fill character must be one (TypeError otherwise).
    str zfill(Int width) const;
    inline str center(Int width) const { return padded(width, " ", '^'); }
    inline str ljust(Int width) const { return padded(width, " ", '<'); }
    inline str rjust(Int width) const { return padded(width, " ", '>'); }
    SNAKEHEAD_INLINE str center(Int width, const str& fill) const { return fill_ok(fill) ? padded(width, fill.view(), '^') : str(); }
    SNAKEHEAD_INLINE str ljust(Int width, const str& fill) const { return fill_ok(fill) ? padded(width, fill.view(), '<') : str(); }
    SNAKEHEAD_INLINE str rjust(Int width, const str& fill) const { return fill_ok(fill) ? padded(width, fill.view(), '>') : str(); }

    Int rfind(const str& part) const;    // -1 when absent
    SNAKEHEAD_INLINE Int index(const str& part) const   // ValueError when absent
    {
        const Int i = find(part);
        if (i.value() < 0) [[unlikely]]
            raise_kind(FaultKind::ValueError, "substring not found");
        return i;
    }
    SNAKEHEAD_INLINE Int rindex(const str& part) const
    {
        const Int i = rfind(part);
        if (i.value() < 0) [[unlikely]]
            raise_kind(FaultKind::ValueError, "substring not found");
        return i;
    }

    list<str> chars() const;   // each code point as a str
    str_each each_char() const;   // for c in s: the same, one made at a time
    // the code point that starts at byte `at`, which moves past it
    str char_at_byte(std::size_t& at) const;

    // find, rfind, index, rindex, count, startswith, endswith within s[start:end], with the
    // positions in code points of the whole string, as CPython adjusts them
    Int find(const str& part, Bound start, Bound end = nullptr) const;
    Int rfind(const str& part, Bound start, Bound end = nullptr) const;
    SNAKEHEAD_INLINE Int index(const str& part, Bound start, Bound end = nullptr) const
    {
        const Int i = find(part, start, end);
        if (i.value() < 0) [[unlikely]]
            raise_kind(FaultKind::ValueError, "substring not found");
        return i;
    }
    SNAKEHEAD_INLINE Int rindex(const str& part, Bound start, Bound end = nullptr) const
    {
        const Int i = rfind(part, start, end);
        if (i.value() < 0) [[unlikely]]
            raise_kind(FaultKind::ValueError, "substring not found");
        return i;
    }
    Int count(const str& part, Bound start, Bound end = nullptr) const;
    bool startswith(const str& prefix, Bound start, Bound end = nullptr) const;
    bool endswith(const str& suffix, Bound start, Bound end = nullptr) const;
    // s.startswith((a, b)): any of a tuple's
    template <class T>
    bool startswith_any(const T& prefixes) const
    {
        return std::apply([&](const auto&... p) { return (startswith(p) || ...); }, prefixes);
    }
    template <class T>
    bool endswith_any(const T& suffixes) const
    {
        return std::apply([&](const auto&... p) { return (endswith(p) || ...); }, suffixes);
    }

    str expandtabs(Int tabsize = 8) const;
    str removeprefix(const str& prefix) const;
    str removesuffix(const str& suffix) const;
    str replace(const str& old, const str& replacement, Int count) const;   // at most count (all if < 0)

    // partition and rpartition: an empty separator is a ValueError
    SNAKEHEAD_INLINE std::tuple<str, str, str> partition(const str& separator) const
    {
        if (separator.view().empty()) [[unlikely]]
            return detail::no_separator<std::tuple<str, str, str>>();
        return partition_on(separator, false);
    }
    SNAKEHEAD_INLINE std::tuple<str, str, str> rpartition(const str& separator) const
    {
        if (separator.view().empty()) [[unlikely]]
            return detail::no_separator<std::tuple<str, str, str>>();
        return partition_on(separator, true);
    }
    std::tuple<str, str, str> partition_on(const str& separator, bool from_right) const;

    // split(sep, maxsplit), rsplit(...), and split(None, maxsplit) on whitespace; maxsplit < 0
    // splits everywhere
    SNAKEHEAD_INLINE list<str> split(const str& separator, Int maxsplit) const
    {
        if (separator.view().empty()) [[unlikely]]
            return detail::no_separator<list<str>>();
        return split_at_most(separator, maxsplit, false);
    }
    inline list<str> rsplit() const { return split_whitespace(-1, true); }
    SNAKEHEAD_INLINE list<str> rsplit(const str& separator, Int maxsplit = -1) const
    {
        if (separator.view().empty()) [[unlikely]]
            return detail::no_separator<list<str>>();
        return split_at_most(separator, maxsplit, true);
    }
    list<str> split_at_most(const str& separator, Int maxsplit, bool from_right) const;
    list<str> split_whitespace(Int maxsplit, bool from_right = false) const;
    list<str> splitlines(bool keepends = false) const;

    inline void trace_fields(Tracer& t) const { t.edge(o_); }

    // Its heap object (null: the empty str), and a str of one: how snakehead::Any holds a str.
    inline StrObject* object() const { return o_; }
    static inline constexpr str of_object(StrObject* o)
    {
        str s;
        s.o_ = o;
        return s;
    }

private:
    SNAKEHEAD_INLINE static bool fill_ok(const str& fill)
    {
        if (fill.size().value() == 1) [[likely]]
            return true;
        raise_kind(FaultKind::TypeError, "The fill character must be exactly one character long");
        return false;
    }
    // the position an index names; IndexError past either end
    SNAKEHEAD_INLINE std::int64_t place(Int index) const
    {
        std::int64_t i = 0;
        (void)find_place(index, i);
        return i;
    }
    template <class I>
    SNAKEHEAD_INLINE bool find_place(I index, std::int64_t& i) const
    {
        const std::int64_t n = size().value();
        if (!detail::index_fits(index, i)) [[unlikely]]
            return false;
        if (i < 0)
            i += n;
        if (static_cast<std::uint64_t>(i) >= static_cast<std::uint64_t>(n)) [[unlikely]] {
            raise_kind(FaultKind::IndexError, "string index out of range");
            return false;
        }
        return true;
    }
    char32_t code_past_ascii(std::int64_t i) const;   // (of a str that is not all ASCII)
    inline bool all_ascii() const { return o_ == nullptr || o_->all_ascii(); }
    bool all_have(std::uint16_t properties) const;   // non-empty, each code point one of them
    bool cased_as(std::uint16_t cased, std::uint16_t other) const;
    str padded(Int width, std::string_view fill, char how) const;

    struct Joined {};
    str(Joined, const str& a, const str& b);
    friend str operator+(const str& a, const str& b);
    StrObject* o_;
};

// len(s)
inline Int len(const str& s) { return s.size(); }

// Comparison in code point order, which is UTF-8's byte order.
// Two strs are most often told apart by their sizes, their first or their last characters: those are
// compared in place, and only then the text between them, by a call.
inline bool operator==(const str& a, const str& b)
{
    const StrObject* const x = a.object();
    const StrObject* const y = b.object();
    if (x == y)
        return true;
    const std::size_t n = x != nullptr ? x->size : 0;
    if (n != (y != nullptr ? y->size : 0))
        return false;
    if (n == 0)
        return true;
    const char* const p = x->data();
    const char* const q = y->data();
    if (p[0] != q[0] || p[n - 1] != q[n - 1])
        return false;
    return n <= 2 || std::memcmp(p + 1, q + 1, n - 2) == 0;
}
inline bool operator!=(const str& a, const str& b) { return !(a == b); }
// With a literal (the compiler writes none with a NUL inside so): no str is made of it, and its
// size, known when compiling, is compared first. (!= is written with ==: from a module, MSVC does
// not find the standard library's rewritten != in a template.)
template <std::size_t N>
SNAKEHEAD_INLINE bool operator==(const str& a, const char (&text)[N])
{
    const StrObject* const o = a.object();
    if constexpr (N == 1)
        return o == nullptr || o->size == 0;
    else
        return o != nullptr && o->size == N - 1 && o->data()[0] == text[0] && std::memcmp(o->data(), text, N - 1) == 0;
}
template <std::size_t N>
SNAKEHEAD_INLINE bool operator!=(const str& a, const char (&text)[N]) { return !(a == text); }
template <std::size_t N>
SNAKEHEAD_INLINE bool operator==(const char (&text)[N], const str& a) { return a == text; }
template <std::size_t N>
SNAKEHEAD_INLINE bool operator!=(const char (&text)[N], const str& a) { return !(a == text); }
// A union that may hold a str (a str | None) with a str or a literal: no union is made of the other.
template <class T, class... Ts>
concept holds_str = (std::is_same_v<Ts, str> || ...) && (std::is_same_v<T, str> || std::is_array_v<T>);
template <class T, class... Ts>
    requires holds_str<T, Ts...>
SNAKEHEAD_INLINE bool operator==(const std::variant<Ts...>& v, const T& s)
{
    const str* const held = std::get_if<str>(&v);
    return held != nullptr && *held == s;
}
template <class T, class... Ts>
    requires holds_str<T, Ts...>
SNAKEHEAD_INLINE bool operator!=(const std::variant<Ts...>& v, const T& s) { return !(v == s); }
template <class T, class... Ts>
    requires holds_str<T, Ts...>
SNAKEHEAD_INLINE bool operator==(const T& s, const std::variant<Ts...>& v) { return v == s; }
template <class T, class... Ts>
    requires holds_str<T, Ts...>
SNAKEHEAD_INLINE bool operator!=(const T& s, const std::variant<Ts...>& v) { return !(v == s); }
// c in "abc", of a literal: no str is made of it; one ASCII character, the usual case, is looked
// for by its byte. The second form takes a code point (s[i] in "abc").
template <std::size_t N>
SNAKEHEAD_INLINE bool text_has(const char (&text)[N], const str& c)
{
    const std::string_view v = c.view();
    if (v.size() == 1)
        return N > 1 && std::memchr(text, v[0], N - 1) != nullptr;
    return std::string_view(text, N - 1).find(v) != std::string_view::npos;
}
bool text_has_code(std::string_view text, char32_t c);
namespace detail {
std::string address_text(const void* p);   // an object's address as CPython's repr() writes it: 0x7f...
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_ord(std::int64_t length);   // ord() of a str of another length than 1
}  // namespace detail
template <std::size_t N>
SNAKEHEAD_INLINE bool text_has(const char (&text)[N], char32_t c)
{
    if (c < 0x80)
        return N > 1 && std::memchr(text, static_cast<int>(c), N - 1) != nullptr;
    return text_has_code(std::string_view(text, N - 1), c);
}
inline bool operator<(const str& a, const str& b) { return a.view() < b.view(); }
inline bool operator<=(const str& a, const str& b) { return a.view() <= b.view(); }
inline bool operator>(const str& a, const str& b) { return a.view() > b.view(); }
inline bool operator>=(const str& a, const str& b) { return a.view() >= b.view(); }

str operator+(const str& a, const str& b);
str repeat(const str& s, std::int64_t times);
namespace detail {
// s * n whose UTF-8 bytes the heap cannot hold, by SPEC.md 4.3's memory rule: true for CPython's
// OverflowError (more than 2**63 - 1 code points), false for a MemoryError (above 2**60 bytes as
// CPython stores the str: 1, 2 or 4 per code point); otherwise the fatal error. The caller asks
// only when the UTF-8 bytes are past detail::max_own_bytes.
SNAKEHEAD_COLD bool repeat_overflows(const str& s, std::int64_t times);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_repeat(const str& s, std::int64_t times);   // one of the two, left pending
}  // namespace detail
// s * n and n * s
SNAKEHEAD_INLINE str operator*(const str& s, Int times)
{
    // (at most 4 bytes of CPython's for each UTF-8 byte: within the runtime's limit, no size raises)
    std::int64_t n;
    if (!detail::count_fits(times, n)) [[unlikely]]
        return str();
    if (n > 0 &&
        request_bytes(s.view().size(), static_cast<std::uint64_t>(n)) > detail::max_own_bytes) [[unlikely]] {
        detail::raise_repeat(s, n);
        return str();
    }
    return repeat(s, n);
}
SNAKEHEAD_INLINE str operator*(Int times, const str& s) { return s * times; }

// s += t of a str local whose object only that local holds (compiler/ocaml/src/lower/eager.ml): the
// text goes into the object, which has room to spare, so a loop of appends copies each byte
// a bounded number of times, where a new str for each would copy the whole text every time.
// The local's `room` is the bytes its object may hold (0: the object may be held elsewhere, or
// came from elsewhere, and is left as it is); an assignment of another value sets it to 0.
//
// A method may return the str it was given where nothing changes: removeprefix(), removesuffix(),
// zfill(), ljust(), rjust(), center(), partition() and rpartition() do. That is safe because the
// compiler reads their receiver through share(), below, which sets the room to 0: the next append
// copies. Only a read that lends the object leaves the room (eager.ml, lends_children): the operands
// of + and *, an index, a slice, a built-in that gives no str. What those give must be an object of
// its own, or one of static storage. replace() is one too, though its receiver is shared.
namespace own {

struct Piece {
    std::string_view text;
    std::int64_t length;   // in code points; -1: not counted
    inline Piece(const str& s) : text(s.view()), length(s.size().value()) {}
    template <std::size_t N>   // a literal, which may hold a NUL
    inline Piece(const char (&s)[N]) : text(s, N - 1), length(-1) {}
};
str append_pieces(const str& s, std::uint64_t& room, const Piece* pieces, std::size_t n);

// s + a + b ..., the operands evaluated before s changes; a piece may be s itself
template <class... T>
inline str append(const str& s, std::uint64_t& room, const T&... pieces)
{
    const Piece all[] = {Piece(pieces)...};
    return append_pieces(s, room, all, sizeof...(pieces));
}

// The local's value where it may be kept (stored, returned, passed): its object is then as
// immutable as any other.
void settle(const str& s);
inline const str& share(const str& s, std::uint64_t& room)
{
    if (room != 0) {
        room = 0;
        if (!s.object()->all_ascii()) [[unlikely]]
            settle(s);
    }
    return s;
}

}  // namespace own

// `for c in s`: the code points as strs, each made as the loop comes to it, from the str as the loop found it (its
// text never changes while this holds it: a str that grows in place is a local nothing else reads, Lexpr).
struct str_each {
    str s;
    struct iterator {
        const str_each* of;
        std::size_t at, next;
        SNAKEHEAD_INLINE str operator*()
        {
            next = at;
            const std::string_view t = of->s.view();
            if (const auto c = static_cast<unsigned char>(t[at]); c < 0x80) [[likely]] {
                next = at + 1;
                return str::of_object(detail::short_str(c));
            }
            return of->s.char_at_byte(next);
        }
        SNAKEHEAD_INLINE iterator& operator++()
        {
            at = next;
            return *this;
        }
        SNAKEHEAD_INLINE bool operator!=(const iterator& end) const { return at != end.at; }
    };
    SNAKEHEAD_INLINE iterator begin() const { return {this, 0, 0}; }
    SNAKEHEAD_INLINE iterator end() const { return {this, s.view().size(), 0}; }
    inline void trace_fields(Tracer& t) const { s.trace_fields(t); }
};
SNAKEHEAD_INLINE str_each str::each_char() const { return {*this}; }

// s += t and s *= n: a new str in s, as in Python (a str is immutable)
inline str& operator+=(str& a, const str& b)
{
    a = a + b;
    return a;
}
SNAKEHEAD_INLINE str& operator*=(str& s, Int times)
{
    s = s * times;
    return s;
}

// repr(s): quoted and escaped as CPython does: the code points str.isprintable() rejects
// (controls, separators other than space, format characters, surrogates, private use and
// unassigned code points), from the Unicode tables.
str repr(const str& s);

// A type object (type(x), a class named as a value) as script code reads it: __name__,
// __qualname__, __module__, and str() and repr() as CPython
// writes them: <class 'int'>, <class '__main__.Shape'>, <enum 'Color'>.
str type_attr_name(const Descriptor* d);
str type_attr_qualname(const Descriptor* d);
str type_attr_module(const Descriptor* d);
str type_repr(const Descriptor* d);
// A type form that is no class (list[int], int | None), as typing.get_type_hints gives it: a
// descriptor of the text, made once per text and kept for the program's run (DescFlags::type_form)
const Descriptor* type_form(const str& text);

// A failed assert with a message: AssertionError(message), the text as the str holds it (a NUL
// is kept), raised (pending); the assert's statement tests after it. (With no message the compiler
// raises raise_kind(AssertionError, "").)
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_assertion(const str& message);   // (errors.cpp; an empty message is one too)

namespace detail {
std::int32_t single_code_point(const str& s);   // -1 when len(s) != 1
std::vector<char32_t> code_points_of(const str& s);
void append_code_point(std::string& out, char32_t c);   // UTF-8
// The text of s.translate(): append(to, c) appends what c maps to, false at an error. With `once` it is asked
// one time for an ASCII character, as CPython asks its table
template <class Append>
bool translate_text(std::string& out, const str& s, Append&& append, bool once = true)
{
    // of an ASCII character: the byte it becomes, and above it how many it becomes (0 or 1), or that it is to be asked
    constexpr unsigned ask = 0x200;
    std::uint16_t known[128];
    std::fill(std::begin(known), std::end(known), static_cast<std::uint16_t>(ask));
    std::string text;
    const auto step = [&](char32_t c) {
        if (!once || c >= 128)
            return static_cast<bool>(append(out, c));
        if (known[c] < ask) {
            if (known[c] != 0)
                out.push_back(static_cast<char>(known[c] & 0xff));
            return true;
        }
        text.clear();
        if (!append(text, c))
            return false;
        if (text.size() <= 1)
            known[c] = text.empty() ? std::uint16_t{0} : static_cast<std::uint16_t>(0x100 | static_cast<unsigned char>(text[0]));
        out += text;
        return true;
    };
    out.reserve(s.view().size());
    if (s.size() == Int(static_cast<std::int64_t>(s.view().size()))) {   // (ASCII alone)
        const std::string_view t = s.view();
        for (std::size_t i = 0; i < t.size();) {
            // (a run of characters that are known: in their places at once, eight by eight)
            char run[256 + 24];
            std::size_t n = 0;
            while (n < 256 && t.size() - i >= 8) {
                unsigned seen = 0;
                std::size_t to = n;
                for (std::size_t k = 0; k < 8; ++k) {
                    const unsigned v = known[static_cast<unsigned char>(t[i + k])];
                    seen |= v;
                    run[to] = static_cast<char>(v);
                    to += v >> 8;
                }
                if (seen >= ask)
                    break;
                n = to;
                i += 8;
            }
            out.append(run, n);
            for (const std::size_t end = (std::min)(t.size(), i + 8); i < end; ++i)
                if (!step(static_cast<unsigned char>(t[i])))
                    return false;
        }
        return true;
    }
    for (const char32_t c : code_points_of(s))
        if (!step(c))
            return false;
    return true;
}
bool parse_float(std::string_view text, double& out);
// int(s): 0 for a valid decimal literal (in out), 1 for an invalid one, 2 for one beyond 64 bits
int parse_int(std::string_view text, std::int64_t& out);
// int(s, base): as CPython's for a base in 2..36 or 0 (a prefix); 3 for a base it rejects
int parse_int_base(std::string_view text, int base, std::int64_t& out);
// int(text, base) of a text the two above found well-formed but past 64 bits (status 2): the big
// int, or CPython's ValueError past 4300 decimal digits (pending, the result 0). Base 0 reads the
// prefix, as parse_int_base does.
SNAKEHEAD_RAISES Int parse_big(std::string_view text, int base);
}  // namespace detail

// The int of the `count` ASCII digits (18 at most) at the character `at`, or -1 (stdlib/datetime.py)
Int digits_at(const str& s, const Int& at, const Int& count);
// os.path.normpath() of a POSIX path (stdlib/posixpath.py)
str posix_normpath(const str& path);

// ord(c)
// ord(s[i]), whose code point the compiler reads with no str of it (str::code_at)
SNAKEHEAD_INLINE Int ord_code(char32_t c) { return static_cast<std::int32_t>(c); }

SNAKEHEAD_INLINE Int ord(const str& c)
{
    const std::int32_t code = detail::single_code_point(c);
    if (code < 0) [[unlikely]] {
        detail::raise_ord(c.size().value());
        return 0;
    }
    return code;
}

str chr_unchecked(std::int64_t code);

// f"{x:spec}": Python's format-spec mini-language, for a spec the compiler has checked
// ([[fill]align][sign][z][#][0][width][,|_][.precision][type]).
str format_int(Int v, std::string_view spec);
str format_u64(std::uint64_t v, std::string_view spec);   // a u64, its whole range
str format_i64(std::int64_t v, std::string_view spec);    // an i64 (beside an int of 32 bits)
str format_float(double v, std::string_view spec);
str format_str(const str& s, std::string_view spec);
str format_bool(bool v, std::string_view spec);   // as an int, as bool.__format__ does with a spec
// a literal spec (no NUL): exact, so that a literal is not ambiguous with the str overload
str format_int(Int v, const char* spec);
str format_u64(std::uint64_t v, const char* spec);
str format_i64(std::int64_t v, const char* spec);
str format_float(double v, const char* spec);
str format_str(const str& s, const char* spec);
str format_bool(bool v, const char* spec);
// The format spec of a % conversion with a * width or precision ("%*d" % (w, x)): its flags
// as written ("-+ #0"), the conversion character, the spec's type ("" for %s), the width (a
// negative one left-aligns, as the - flag) and the precision if it has one (a negative one is 0).
str percent_spec(const str& flags, const str& conversion, const str& type, Int width, bool has_precision, Int precision);
// f"{x:{w}.{p}f}": a spec made when the program runs, checked then as CPython checks it
// (ValueError with its message); an empty one formats as str() does.
namespace detail {
// why CPython rejects the spec for a value of this kind ('i' int, 'b' bool, 'f' float, 's' str), or
// an empty string
std::string spec_problem(char kind, std::string_view spec);
}
SNAKEHEAD_INLINE bool spec_ok(char kind, const str& spec)
{
    const std::string why = detail::spec_problem(kind, spec.view());
    if (why.empty()) [[likely]]
        return true;
    raise_kind(FaultKind::ValueError, why.data(), why.size());
    return false;
}
SNAKEHEAD_INLINE str format_int(Int v, const str& spec)
{
    return spec_ok('i', spec) ? format_int(v, spec.view()) : str();
}
SNAKEHEAD_INLINE str format_i64(std::int64_t v, const str& spec)
{
    return spec_ok('i', spec) ? format_i64(v, spec.view()) : str();
}
SNAKEHEAD_INLINE str format_u64(std::uint64_t v, const str& spec)
{
    return spec_ok('i', spec) ? format_u64(v, spec.view()) : str();
}
SNAKEHEAD_INLINE str format_float(double v, const str& spec)
{
    return spec_ok('f', spec) ? format_float(v, spec.view()) : str();
}
SNAKEHEAD_INLINE str format_str(const str& s, const str& spec)
{
    return spec_ok('s', spec) ? format_str(s, spec.view()) : str();
}
SNAKEHEAD_INLINE str format_bool(bool v, const str& spec)
{
    return spec_ok('b', spec) ? (spec.view().empty() ? str(v ? "True" : "False") : format_bool(v, spec.view())) : str();
}
// chr(i)
SNAKEHEAD_INLINE str chr(Int code)
{
    if (!code.is_small() || code.value() < 0 || code.value() > 0x10FFFF) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "chr() arg not in range(0x110000)"), str();
    return chr_unchecked(code.value());
}
// "%c" % code: chr(code), with CPython's OverflowError past the range (chr's is a ValueError)
SNAKEHEAD_INLINE str percent_chr(Int code)
{
    if (!code.is_small() || code.value() < 0 || code.value() > 0x10FFFF) [[unlikely]]
        return raise_kind(FaultKind::OverflowError, "%c arg not in range(0x110000)"), str();
    return chr_unchecked(code.value());
}

// float(s): Python's syntax (surrounding whitespace, underscores between digits,
// inf/infinity/nan in any case); ValueError otherwise.
SNAKEHEAD_INLINE double parse_float(const str& s)
{
    double value = 0.0;
    if (!detail::parse_float(s.view(), value)) [[unlikely]] {
        raise_built(FaultKind::ValueError, [&] {
            std::string message = "could not convert string to float: ";
            message += repr(s).view();
            return message;
        });
    }
    return value;
}

// Dict keys and set elements: int, float, str, bool, and tuples of them. Their order is
// insertion order (a set is walked only through sorted()), so the hash needs only to agree
// with equality.
namespace detail {
// splitmix64's finaliser
inline std::uint64_t key_mix(std::uint64_t x)
{
    x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9ULL;
    x = (x ^ (x >> 27)) * 0x94d049bb133111ebULL;
    return x ^ (x >> 31);
}
// What hash_key(Int) mixes of a 64-bit value, without making the Int: the value in the small
// range, else the hash() a big one has (CPython's: the magnitude modulo 2**61 - 1, signed, -1
// made -2), so that a std::int64_t key, a float's bits and a key of a fixed width hash as the
// int does with no allocation (a host's dict lookup may not allocate)
inline std::uint64_t key_bits(std::int64_t x)
{
#if SNAKEHEAD_BIGINT
    constexpr std::int64_t small = std::int64_t{1} << 62;
    if (x >= small || x < -small) [[unlikely]] {
        const std::uint64_t m = x < 0 ? 0 - static_cast<std::uint64_t>(x) : static_cast<std::uint64_t>(x);
        const auto h = static_cast<std::int64_t>(m % ((std::uint64_t(1) << 61) - 1));
        const std::int64_t r = x < 0 ? -h : h;
        return static_cast<std::uint64_t>(r == -1 ? -2 : r);
    }
#endif
    return static_cast<std::uint64_t>(x);
}
// An unsigned 64-bit value at or above 2**63 is the int it is (always big), not the negative
// int64 its bits read as
inline std::uint64_t key_bits(std::uint64_t x)
{
#if SNAKEHEAD_BIGINT
    if (x > static_cast<std::uint64_t>(INT64_MAX)) [[unlikely]]
        return x % ((std::uint64_t(1) << 61) - 1);
#endif
    return key_bits(static_cast<std::int64_t>(x));
}
}  // namespace detail

inline std::uint64_t hash_key(Int v)
{
    // the value's bits mixed (of a big one, its hash: equal values, equal keys)
#if SNAKEHEAD_BIGINT
    if (!v.is_small()) [[unlikely]]
        return detail::key_mix(static_cast<std::uint64_t>(bigint::hash(v.word())));
#endif
    return detail::key_mix(static_cast<std::uint64_t>(v.value()));
}
inline std::uint64_t hash_key(bool v) { return hash_key(Int(v ? 1 : 0)); }
std::uint64_t hash_key(const str& s);
inline bool key_equal(Int a, Int b) { return a == b; }
inline bool key_equal(bool a, bool b) { return a == b; }
inline bool key_equal(const str& a, const str& b) { return a == b; }

namespace detail {
// Whether hash_key and key_equal of a K run code of the program (an object's __hash__ and
// __eq__), which may be seen to run, may answer otherwise the next time and may change the very
// table that is searched. Then an entry keeps its hash, as CPython's do: a key is hashed once by
// each operation, __eq__ is called only for an equal hash, and an object is equal to itself.
template <class K>
inline constexpr bool key_runs_code = !(std::is_arithmetic_v<K> || std::is_enum_v<K>);
template <>
inline constexpr bool key_runs_code<Int> = false;
template <>
inline constexpr bool key_runs_code<str> = false;
template <class... Ts>
inline constexpr bool key_runs_code<std::variant<Ts...>> = (key_runs_code<Ts> || ...);
template <>
inline constexpr bool key_runs_code<std::monostate> = false;
template <class A, class B>
inline constexpr bool key_runs_code<std::pair<A, B>> = key_runs_code<A> || key_runs_code<B>;
template <class... Ts>
inline constexpr bool key_runs_code<std::tuple<Ts...>> = (key_runs_code<Ts> || ...);
}  // namespace detail

// a union key: its member's (None's for std::monostate); members of different types differ
inline std::uint64_t hash_key(std::monostate) { return 0x5bd1e995ULL; }
inline bool key_equal(std::monostate, std::monostate) { return true; }
namespace detail {
// The class whose objects the __eq__ of a union's member takes: members with one of the same are compared
// as that (Types.eq_family), whichever each is; void where there is none
template <class C, class R>
R* eq_operand(bool (C::*)(R*));
template <class T>
struct EqFamily {
    using type = void;
};
template <class T>
    requires requires { eq_operand(&T::eq_); }
struct EqFamily<T*> {
    using type = std::remove_pointer_t<decltype(eq_operand(&T::eq_))>;
};
template <class T>
using eq_family_t = typename EqFamily<T>::type;
template <class A, class B>
inline constexpr bool one_family = !std::is_same_v<A, B> && !std::is_void_v<eq_family_t<A>> && std::is_same_v<eq_family_t<A>, eq_family_t<B>>;
// Whether a union has two members of one family
template <class A, class... Ts>
inline constexpr bool has_family = !std::is_void_v<eq_family_t<A>> && (one_family<A, Ts> || ...);
template <class... Ts>
inline constexpr bool any_family = (has_family<Ts, Ts...> || ...);
// f(x, y) of two members of one family; false for others. A union with no such two makes no code for its pairs: they
// are the square of its members, 900 functions for one of 30.
template <class F, class... Ts>
bool of_family(const std::variant<Ts...>& a, const std::variant<Ts...>& b, F f)
{
    if constexpr (any_family<Ts...>)
        return std::visit([&](const auto& x, const auto& y) -> bool {
            using X = std::decay_t<decltype(x)>;
            using Y = std::decay_t<decltype(y)>;
            if constexpr (one_family<X, Y>)
                return f(static_cast<eq_family_t<X>*>(x), static_cast<eq_family_t<X>*>(y));
            else
                return false;
        }, a, b);
    else
        return false;
}
}  // namespace detail
template <class... Ts>
std::uint64_t hash_key(const std::variant<Ts...>& v)
{
    return std::visit([&](const auto& x) -> std::uint64_t {
        if constexpr (std::is_void_v<detail::eq_family_t<std::decay_t<decltype(x)>>>)
            return hash_key(x) ^ v.index();
        else
            return hash_key(x);   // (an equal key may be of another member)
    }, v);
}
template <class... Ts>
bool key_equal(const std::variant<Ts...>& a, const std::variant<Ts...>& b)
{
    if (a.index() != b.index())
        return detail::of_family(a, b, [](auto* x, auto* y) { return key_equal(x, y); });
    return std::visit([&](const auto& x) -> bool {
        return key_equal(x, *std::get_if<std::decay_t<decltype(x)>>(&b));
    }, a);
}

// A float: -0.0 and 0.0 are one key, hashed alike. A nan is found by its bits (detail::same_float).
inline std::uint64_t hash_key(double v)
{
    if (v == 0.0)
        v = 0.0;
    std::uint64_t bits;
    std::memcpy(&bits, &v, sizeof bits);
    return detail::key_mix(detail::key_bits(static_cast<std::int64_t>(bits)));
}
inline bool key_equal(double a, double b)
{
    std::uint64_t x, y;   // (what is found mostly has the same bits: detail::same_float, but for the order of its tests)
    std::memcpy(&x, &a, sizeof x);
    std::memcpy(&y, &b, sizeof y);
    return x == y || (x | y) << 1 == 0;   // (the two zeros)
}

// A fixed-width number (snakehead.i8 ... u64, f32): as the int or float it reads as.
template <class T>
    requires(std::is_integral_v<T> && !std::is_same_v<T, bool> && !std::is_same_v<T, std::int64_t>)
std::uint64_t hash_key(T v)
{
    if constexpr (std::is_unsigned_v<T>)
        return detail::key_mix(detail::key_bits(static_cast<std::uint64_t>(v)));
    else
        return detail::key_mix(detail::key_bits(static_cast<std::int64_t>(v)));
}
inline std::uint64_t hash_key(std::int64_t v) { return detail::key_mix(detail::key_bits(v)); }
inline std::uint64_t hash_key(float v) { return hash_key(static_cast<double>(v)); }
template <class T>
    requires(std::is_arithmetic_v<T> && !std::is_same_v<T, bool> && !std::is_same_v<T, double>)
bool key_equal(T a, T b)
{
    return detail::same_item(a, b);
}

// Tuples, nested too: declared before any is defined, so that each finds the others.
template <class A, class B>
std::uint64_t hash_key(const std::pair<A, B>& p);
template <class... Ts>
std::uint64_t hash_key(const std::tuple<Ts...>& t);
template <class A, class B>
bool key_equal(const std::pair<A, B>& a, const std::pair<A, B>& b);
template <class... Ts>
bool key_equal(const std::tuple<Ts...>& a, const std::tuple<Ts...>& b);
template <class T>
std::uint64_t hash_key(const tuple_of<T>& t);
template <class T>
bool key_equal(const tuple_of<T>& a, const tuple_of<T>& b);

namespace detail {
// Whether a hash of several parts goes on after one of type K: not where its __hash__ raised
template <class K>
SNAKEHEAD_INLINE bool hashes_on()
{
    if constexpr (key_runs_code<K>)
        return !raised();
    else
        return true;
}
}  // namespace detail

// A tuple: its elements' hashes combined, its elements compared in turn.
inline std::uint64_t hash_combine(std::uint64_t h, std::uint64_t x) { return detail::key_mix(detail::key_bits(static_cast<std::int64_t>(h * 31 + x))); }
template <class A, class B>
std::uint64_t hash_key(const std::pair<A, B>& p)
{
    const std::uint64_t h = hash_key(p.first);
    return detail::hashes_on<A>() ? hash_combine(h, hash_key(p.second)) : 0;
}
template <class... Ts>
std::uint64_t hash_key(const std::tuple<Ts...>& t)
{
    std::uint64_t h = 0;
    std::apply([&](const auto&... xs) { static_cast<void>(((h = hash_combine(h, hash_key(xs)), detail::hashes_on<std::decay_t<decltype(xs)>>()) && ...)); }, t);
    return h;
}
// tuple[T, ...]: as a fixed tuple of the same length
template <class T>
std::uint64_t hash_key(const tuple_of<T>& t)
{
    std::uint64_t h = 0;
    for (std::int64_t i = 0; i < t.size().value() && detail::hashes_on<T>(); i++)
        h = hash_combine(h, hash_key(t.unchecked(i)));
    return h;
}
template <class T>
bool key_equal(const tuple_of<T>& a, const tuple_of<T>& b)
{
    if (a.size() != b.size())
        return false;
    for (std::int64_t i = 0; i < a.size().value(); i++)
        if (!key_equal(a.unchecked(i), b.unchecked(i)))
            return false;
    return true;
}
// A dataclass's fields hashed together: the __hash__ @dataclass generates (frozen, or
// unsafe_hash), which agrees with its __eq__ as a tuple of the fields would.
template <class... Ts>
std::uint64_t hash_fields(const Ts&... xs)
{
    std::uint64_t h = 0;
    static_cast<void>(((h = hash_combine(h, hash_key(xs)), detail::hashes_on<Ts>()) && ...));
    return h;
}
template <class A, class B>
bool key_equal(const std::pair<A, B>& a, const std::pair<A, B>& b)
{
    return key_equal(a.first, b.first) && key_equal(a.second, b.second);
}
template <class... Ts>
bool key_equal(const std::tuple<Ts...>& a, const std::tuple<Ts...>& b)
{
    return [&]<std::size_t... I>(std::index_sequence<I...>) {
        return (key_equal(std::get<I>(a), std::get<I>(b)) && ...);
    }(std::index_sequence_for<Ts...>{});
}

// The text of a value, as print() and f-strings show it.
std::string to_text(const str& s);
std::string to_text(std::int64_t v);
std::string to_text(Int v);
// v, an f-string's piece whose text is made after the pieces to its right are evaluated: CPython's
// ValueError now where it has more than 4300 digits (to_text raises it)
#if SNAKEHEAD_BIGINT
SNAKEHEAD_COLD void int_text_big(Int v);
SNAKEHEAD_INLINE Int int_text(Int v)
{
    if (!v.is_small()) [[unlikely]]
        int_text_big(v);
    return v;
}
#else
SNAKEHEAD_INLINE Int int_text(Int v) { return v; }
#endif
std::string to_text(int v);
// std::int32_t where it is a long, neither int nor std::int64_t (newlib on a 32-bit target):
// without it a list[i32] had no text of its items.
template <class T>
    requires(std::is_same_v<T, std::int32_t> && !std::is_same_v<T, int>)
std::string to_text(T v)
{
    return to_text(static_cast<int>(v));
}
std::string to_text(double v);          // repr(): shortest round trip, Python's spelling
std::string to_text(bool v);
// a fixed-width unsigned number (u32, u64; the narrower ones are promoted to int)
std::string to_text(std::uint64_t v);
inline std::string to_text(std::uint32_t v) { return to_text(static_cast<std::int64_t>(v)); }
std::string to_text(const char* s);
inline std::string to_text(const std::string& s) { return s; }   // fixed() pieces
inline std::string to_text(std::nullptr_t) { return "None"; }      // print(None)
inline std::string to_text(NoneType) { return "None"; }            // ... held in a dict or a field
// a type object (an element of a list[type[C]], a value of get_type_hints()): <class 'mod.C'>
inline std::string to_text(const Descriptor* d) { return d ? type_repr(d).text() : "None"; }

// an object, or None (a `T | None` is a pointer that may be null)
template <class T>
auto to_text(T* object) -> decltype(object->repr_(), std::string())
{
    return object ? object->repr_().text() : "None";
}

// a field of an object type (print(node.parent)): as its pointer, not as the bool it converts to
template <class T>
auto to_text(const member<T>& field) -> decltype(field->repr_(), std::string())
{
    return to_text(field.get());
}

// a frozen value dataclass: a struct with its repr_
template <class T>
auto to_text(const T& value) -> decltype(value.repr_(), std::string())
{
    return value.repr_().text();
}

// tuples, as (1, 'a') and a 1-tuple as (1,); declared before repr_text, which finds them for
// elements (argument-dependent lookup would look in std only)
template <class A, class B>
std::string to_text(const std::pair<A, B>& p);
template <class... Ts>
std::string to_text(const std::tuple<Ts...>& t);
template <class... Ts>
std::string to_text(const std::variant<Ts...>& v);
template <class T>
std::string to_text(const tuple_of<T>& xs);

// A Flag value's name: a member's (the first with that value), or the names of the one-bit
// members it has in the order they are defined, joined by |, with the bits no member has as a
// number (an IntFlag's); empty when it has no member's bit.
inline std::string flag_name(std::int64_t v, const std::int64_t* values, const char* const* names, int n)
{
    for (int i = 0; i < n; i++)
        if (values[i] == v)
            return names[i];
    std::string out;
    std::int64_t rest = v;
    // the members of one bit, in the order they are defined, as CPython's (which goes by bit where the values ascend: the
    // same order); a second name of a bit finds it taken
    for (int i = 0; i < n; i++) {
        const std::int64_t b = values[i];
        if (b <= 0 || (b & (b - 1)) != 0 || (rest & b) == 0)
            continue;
        out += out.empty() ? "" : "|";
        out += names[i];
        rest &= ~b;
    }
    if (rest == v)
        return "";
    if (rest != 0)
        out += "|" + std::to_string(rest);
    return out;
}

// ~ of an IntFlag value: its bits flipped up to the highest of its members' and its own.
inline std::int64_t flag_invert(std::int64_t v, std::int64_t mask)
{
    std::int64_t top = mask > v ? mask : v;
    std::int64_t all = 0;
    while (all < top)
        all = (all << 1) | 1;
    return all ^ v;
}

// An element as a container shows it: strs by repr, everything else as print does.
inline std::string repr_text(const str& s) { return repr(s).text(); }
// a union element: its member's (an Enum's found next to it)
template <class... Ts>
std::string repr_text(const std::variant<Ts...>& v);
template <class T>
std::string repr_text(const T& v)
{
    if constexpr (requires { to_text(v); })
        return to_text(v);
    else
        return "<object>";   // a type argument no print of the instance reaches (Passes.check_type_args): a virtual repr_ is instantiated all the same
}

template <class... Ts>
std::string repr_text(const std::variant<Ts...>& v)
{
    return std::visit([](const auto& x) -> std::string {
        if constexpr (std::is_same_v<std::decay_t<decltype(x)>, std::monostate>)
            return "None";
        else
            return repr_text(x);
    }, v);
}

// A value as print, str() and f-strings show it: an object by its __str__ where its class has a
// str_() (its own, an inherited one, or the default one, which calls repr_:), a null
// pointer as None, anything else as to_text. Containers show their elements by repr_text.
template <class T>
std::string str_text(const T& v)
{
    if constexpr (std::is_array_v<T>)
        return std::string(v, std::extent_v<T> - 1);   // a literal, which may hold a NUL
    else if constexpr (std::is_pointer_v<T>) {
        if constexpr (requires { v->str_(); })
            return v ? v->str_().text() : std::string("None");
        else
            return to_text(v);
    } else if constexpr (requires { v.str_(); })
        return v.str_().text();
    else if constexpr (requires { v.get()->str_(); })
        return str_text(v.get());   // a field of an object type (a snakehead::member)
    else
        return to_text(v);
}

// a union (a type parameter's, in generic code): its member's
template <class... Ts>
std::string to_text(const std::variant<Ts...>& v)
{
    return std::visit([](const auto& x) -> std::string {
        if constexpr (std::is_same_v<std::decay_t<decltype(x)>, std::monostate>)
            return "None";
        else
            return str_text(x);
    }, v);
}

namespace detail {
// v's repr put after `out`, and whether the text goes on: a __repr__ (or an int of more than 4300 digits) may
// raise, and nothing more of the program's runs then
template <class T>
inline constexpr bool text_raises = !(std::is_arithmetic_v<T> || std::is_same_v<T, str> || (!SNAKEHEAD_BIGINT && std::is_same_v<T, Int>));
// ... of a number and a str, without a text of its own between
void put_repr(std::string& out, const str& s);
void put_repr(std::string& out, std::int64_t v);
void put_repr(std::string& out, double v);
template <class T>
SNAKEHEAD_INLINE bool add_repr(std::string& out, const T& v)
{
    if constexpr (std::is_same_v<T, str> || std::is_same_v<T, double> || std::is_same_v<T, std::int64_t>)
        return put_repr(out, v), true;
    if constexpr (std::is_same_v<T, Int>) {
#if SNAKEHEAD_BIGINT
        if (v.is_small()) [[likely]]
#endif
            return put_repr(out, static_cast<std::int64_t>(v.value())), true;
    }
    if constexpr (std::is_pointer_v<T> && requires { v->repr_().view(); })
        out += v ? v->repr_().view() : std::string_view("None");
    else
        out += repr_text(v);
    if constexpr (text_raises<T>)
        return !raised();
    else
        return true;
}
}  // namespace detail

template <class A, class B>
std::string to_text(const std::pair<A, B>& p)
{
    std::string out = "(";
    if (detail::add_repr(out, p.first)) {
        out += ", ";
        (void)detail::add_repr(out, p.second);
    }
    out += ")";
    return out;
}

template <class... Ts>
std::string to_text(const std::tuple<Ts...>& t)
{
    std::string out = "(";
    bool first = true;
    std::apply([&](const auto&... xs) { static_cast<void>(((out += (first ? "" : ", "), first = false, detail::add_repr(out, xs)) && ...)); }, t);
    if (sizeof...(Ts) == 1)
        out += ",";
    out += ")";
    return out;
}

namespace detail {
// Whether the text of a container of such items may come to the container again: only through an object's __repr__ or a
// container inside it. repr_guard then keeps it by its identity, and it is CPython's [...] there.
template <class T>
inline constexpr bool text_comes_back = !std::is_arithmetic_v<T> && !std::is_same_v<T, Int> && !std::is_same_v<T, str>;
struct no_guard {
    SNAKEHEAD_INLINE explicit no_guard(const void*) {}
    SNAKEHEAD_INLINE static constexpr bool running() { return false; }
};
template <class... Ts>
using text_guard = std::conditional_t<(text_comes_back<Ts> || ...), repr_guard, no_guard>;
}  // namespace detail

// print([1, 'a'])
template <class T>
std::string to_text(const list<T>& given)
{
    const detail::text_guard<T> guard(given.object());
    if (guard.running())
        return "[...]";
    // (an element's own __repr__ may change the list, as CPython's repr sees)
    constexpr bool runs = !std::is_arithmetic_v<T> && !std::is_same_v<T, Int> && !std::is_same_v<T, str>;
    const list<T> xs = given.template walked<runs>();
    const shadow::Kept<list<T>> kept(xs);
    std::string out = "[";
    for (std::int64_t i = 0;; ++i) {
        const std::optional<T> x = xs.at_now(i);
        if (!x)
            break;
        const shadow::Kept<T> kept_x(*x);
        if (i > 0)
            out += ", ";
        if (!detail::add_repr(out, *x))
            break;
    }
    return out + "]";
}

// print(args) of *args: (1, 2), (1,) and ()
template <class T>
std::string to_text(const tuple_of<T>& xs)
{
    const detail::text_guard<T> guard(xs.object());
    if (guard.running())
        return "(...)";
    std::string out = "(";
    bool first = true;
    for (const T& x : xs) {
        if (!first)
            out += ", ";
        if (!detail::add_repr(out, x))
            break;
        first = false;
    }
    if (xs.size().value() == 1)
        out += ",";
    return out + ")";
}

// str(x)
inline str to_str(const str& s) { return s; }
// repr(x) of a type parameter's value or a `T | None` of one, whatever the instance's type is
template <class T>
str repr_of(const T& v) { return str(repr_text(v)); }
// str(x) of a `T | None`: None, or its __str__ (str_text)
template <class T>
str to_str(T* object) { return str(str_text(object)); }
template <class T>
str to_str(const member<T>& field) { return str(str_text(field.get())); }
inline str to_str(Int v) { return str(to_text(v)); }
inline str to_str(double v) { return str(to_text(v)); }
inline str to_str(bool v) { return str(to_text(v)); }
inline str to_str(std::uint64_t v) { return str(to_text(v)); }   // a u64: the whole range
inline str to_str(std::int64_t v) { return str(to_text(v)); }    // an i64 or a u32 beside an int of 32 bits
inline str to_str(std::uint32_t v) { return str(to_text(v)); }

// f"{x:.3f}"
std::string fixed(double v, int digits);

namespace detail {
// A part of an f-string that is text already: a str's object (null: empty), or `size` bytes.
struct TextPart {
    const void* at;
    std::int64_t size;   // -1: `at` is a StrObject
};
// The parts in one str: one allocation of its size.
str join_parts(const TextPart* parts, std::size_t n);

// Whether a part is text (a str, a literal, a text of the runtime's), or a number, whose text
// the runtime makes without running any code of the program's: the parts before it may then be
// read after it.
template <class T>
inline constexpr bool is_literal_part = std::is_array_v<T> && std::is_same_v<std::remove_cv_t<std::remove_extent_t<T>>, char>;
template <class T>
inline constexpr bool is_number_part = std::is_same_v<T, Int> || std::is_arithmetic_v<T>;
template <class T>
inline constexpr bool is_plain_part = std::is_same_v<T, str> || std::is_same_v<T, std::string> || is_literal_part<T> || is_number_part<T>;

// A plain part; a number's text in `held`, the next free of the caller's.
template <class T>
SNAKEHEAD_INLINE TextPart plain_part(const T& v, [[maybe_unused]] std::string*& held)
{
    if constexpr (std::is_same_v<T, str>)
        return {v.object(), -1};
    else if constexpr (is_literal_part<T>)
        return {v, static_cast<std::int64_t>(std::extent_v<T>) - 1};
    else if constexpr (std::is_same_v<T, std::string>)
        return {v.data(), static_cast<std::int64_t>(v.size())};
    else {
        *held = to_text(v);
        const std::string& text = *held++;
        return {text.data(), static_cast<std::int64_t>(text.size())};
    }
}
}  // namespace detail

// f"..." pieces joined. Strs and numbers are copied once, into the result.
template <class... Parts>
str format(const Parts&... parts)
{
    // (always a new str, f"{s}" too: the compiler grows s in place after it)
    if constexpr (sizeof...(Parts) > 0 && (detail::is_plain_part<Parts> && ...)) {
        constexpr std::size_t numbers = (std::size_t{0} + ... + (detail::is_number_part<Parts> ? 1 : 0));
        std::string held[numbers + 1];
        std::string* next = held;
        const detail::TextPart all[] = {detail::plain_part(parts, next)...};
        return detail::join_parts(all, sizeof...(Parts));
    } else {
        std::string out;
        static_cast<void>(((out += str_text(parts), !detail::text_raises<Parts> || !raised()) && ...));
        return str(std::move(out));
    }
}

// The program's two outputs (docs/design/output.md): the runtime writes them itself, with buffers of its own.
enum class Stream : int { out = 1, err = 2 };

// A line, and its newline after it.
void write_line(Stream stream, const std::string& line);

// Where print()'s lines go, from every thread of the process (a job's too): sink(stream, line,
// data) receives each line (without its newline) instead of the stream; null, the stream. Each
// call is one whole line, so two threads' lines never mix within a line; the sink is called
// outside the runtime's lock, so it may be called from two threads at once (it must be safe to
// be) and may print itself. A thread that read the sink just before it was changed may still
// call the old one once: keep its data alive until running jobs have ended. Without a sink, each
// write to the stream is made under the lock.
using StreamSink = void (*)(Stream stream, const std::string& line, void* data);
void set_stream_sink(StreamSink sink, void* data);
namespace detail {
// A host's sink of any type, and what calls it with the stream as that type has it.
using AnySink = void (*)();
void set_sink(void (*call)(AnySink sink, Stream stream, const std::string& line, void* data), AnySink sink, void* data);
}  // namespace detail
// Whether each "\x1e" a program writes to stdout goes out twice: the REPL's device marks the end of a
// chunk with one, which the host tells from a program's own so (docs/design/repl.md, 2).
void escape_marks(bool on) noexcept;

// One write of print() (an argument, a separator, the end) added to [text], as CPython's stream
// encodes each: a lone surrogate on stdout raises UnicodeEncodeError (strict) after writing
// [text], the earlier writes; on stderr it becomes \udxxx (backslashreplace). False with an exception
// pending, that one or what making the piece raised, the earlier writes written.
bool print_piece(Stream stream, std::string& text, const std::string& piece);

// An argument of print() whose text code of the program's may make, which may print itself or raise: an object
// (text_of) that print() asks for the text when it comes to it, what is before it written.
template <class T>
struct StrOf {
    using LateText = void;
    T* of;
    str text() const { return of->str_(); }
};
template <class T>
    requires requires(T* o) { o->str_(); }
StrOf<T> text_of(T* o) { return {o}; }

void write_text(Stream stream, const std::string& text);
// [turn]: of print_in_turn(), whose every argument is as such an object, but a number or a str.
template <bool turn = false, class T>
bool print_argument(Stream stream, std::string& text, const T& arg)
{
    constexpr bool late = requires { typename T::LateText; };
    if constexpr (late || (turn && !std::is_array_v<T> && !detail::is_plain_part<T>)) {
        if (!text.empty()) {
            write_text(stream, text);
            text.clear();
            if constexpr (turn)
                shadow::safe_point();   // (the arguments are in slots of the caller's frame: compiler/ocaml/src/lower/shadow.ml)
        }
    }
    if constexpr (late) {
        const str made = arg.text();
        return !raised() && print_piece(stream, text, std::string(made.view()));
    } else {
        return print_piece(stream, text, str_text(arg));
    }
}

// print(a, b, ...) with Python's separator and end.
template <class... Args>
void print(const Args&... args)
{
    std::string line;
    bool first = true;
    if (((first ? void() : void(line += ' '), first = false, print_argument(Stream::out, line, args)) && ...))
        write_line(Stream::out, line);
}

// The same where the texts of several arguments may run code of the program's, which may print or raise: each text is
// made once what is before it is written, and none after one that raised.
template <class... Args>
void print_in_turn(const Args&... args)
{
    std::string line;
    bool first = true;
    if (((first ? void() : void(line += ' '), first = false, print_argument<true>(Stream::out, line, args)) && ...))
        write_line(Stream::out, line);
}

// print(..., file=sys.stderr)
template <class... Args>
void print_stderr(const Args&... args)
{
    std::string line;
    bool first = true;
    if (((first ? void() : void(line += ' '), first = false, print_argument(Stream::err, line, args)) && ...))
        write_line(Stream::err, line);
}

// Text that may hold newlines and need not end with one (print's sep= and end=): written as it
// is to the stream; a line sink (set_stream_sink) gets each line once its newline is written,
// the start of a line written by an earlier call put before it.
void write_text(Stream stream, const std::string& text);
// print(..., flush=True): what was printed to stdout (or stderr) handed on now
void flush_printed(bool err);

// sys.stdout.buffer's and sys.stderr's bytes (bytes.hpp, write_output): to the stream print() writes
// to, after what it wrote, "\n" as it is on Windows too; a line sink gets them as text.
void write_raw(Stream stream, std::string_view data);
void flush_stream(Stream stream);
// Whether the standard output goes out at the end of each line, from now on.
void set_line_buffering(bool on);

namespace detail {
// What the runtime itself says on the errors' output: what was printed goes out first, then the text at once,
// whatever sink is set. `last`: the process ends or has no memory left, so no lock is waited for.
void write_report(std::string_view text, bool last = false);
// Before the process ends without its exit functions (std::_Exit): both outputs, no lock waited for.
void flush_last();
// What is printed, kept or sent to the other stream (bytes.hpp, push_output)
std::int64_t open_kept();
void close_kept(std::int64_t number);
std::string take_kept(std::int64_t number);
void push_redirect(Stream stream, std::int64_t to);
void pop_redirect(Stream stream, std::int64_t to);
// The VM's marks (docs/design/repl.md): bytes to the standard output that escape_marks() leaves alone.
void write_mark(std::string_view bytes);
}  // namespace detail

namespace detail {
// Lines of the runtime's own put together before (snakehead.log's), to stderr or stdout in one write: not
// print()'s, so no line sink gets them. Gives 0, or the errno of what kept them from being written; that is raised
// nowhere, and the program's end tells it (exit status 120, as after a print() that was lost).
// ("C++": the collector, which is of no module, calls it.)
extern "C++" int write_whole(bool err, std::string_view text);
// Whether the process is a program of its own (run_main; the VM's shvm), whose environment is its user's.
extern bool stand_alone;
}  // namespace detail

// The start of a line this thread wrote with print(end=...) and never ended, given to the sink as
// a line of its own (a job's thread calls it when the job ends).
void flush_partial_lines();

// print(a, b, ..., sep=s, end=e)
template <bool turn = false, class S, class E, class... Args>
void print_to(Stream stream, const S& sep, const E& end, const Args&... args)
{
    const std::string between = str_text(sep);
    std::string text;
    bool first = true;
    if ((((first || print_piece(stream, text, between)) && (first = false, print_argument<turn>(stream, text, args))) && ...)
        && print_piece(stream, text, str_text(end)))
        write_text(stream, text);
}
template <class S, class E, class... Args>
void print_with(const S& sep, const E& end, const Args&... args)
{
    print_to(Stream::out, sep, end, args...);
}
template <class S, class E, class... Args>
void print_stderr_with(const S& sep, const E& end, const Args&... args)
{
    print_to(Stream::err, sep, end, args...);
}
template <class S, class E, class... Args>
void print_in_turn_with(const S& sep, const E& end, const Args&... args)
{
    print_to<true>(Stream::out, sep, end, args...);
}
template <class S, class E, class... Args>
void print_stderr_in_turn_with(const S& sep, const E& end, const Args&... args)
{
    print_to<true>(Stream::err, sep, end, args...);
}

// A host function's `X | None` of a value type X (int, float, bool, a fixed-width type, str) is
// std::optional of X's host form in its C++ signature (std::int64_t for an int, std::string_view
// for a str, valid for the call), where generated code holds std::variant<X, std::monostate>:
// host_optional converts an argument, host_unoptional<V> a result (a str copied).
template <class T>
SNAKEHEAD_INLINE auto host_optional(const std::variant<T, std::monostate>& v)
{
    if constexpr (std::is_same_v<T, Int>) {
        if (const Int* x = std::get_if<0>(&v))
            return std::optional<std::int64_t>(host_int(*x));
        return std::optional<std::int64_t>();
    } else if constexpr (std::is_same_v<T, str>) {
        if (const str* x = std::get_if<0>(&v))
            return std::optional<std::string_view>(x->view());
        return std::optional<std::string_view>();
    } else {
        if (const T* x = std::get_if<0>(&v))
            return std::optional<T>(*x);
        return std::optional<T>();
    }
}
template <class V, class O>
SNAKEHEAD_INLINE V host_unoptional(const std::optional<O>& o)
{
    using T = std::variant_alternative_t<0, V>;
    if (!o)
        return V{std::in_place_index<1>};
    if constexpr (std::is_same_v<T, Int>)
        return V{std::in_place_index<0>, host_int_result(static_cast<std::int64_t>(*o))};
    else
        return V{std::in_place_index<0>, T(*o)};
}

}  // namespace snakehead

#include "stdio.hpp"
