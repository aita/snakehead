// SPDX-License-Identifier: MIT
// snakehead::bytes and snakehead::bytearray. A bytes is immutable, one heap object laid out as a
// str is: the header with the length, then the bytes and a NUL (a C API may take them as a
// `const char*`, as snakehead.ffi's `char *` will). A bytearray is a handle to a growable
// buffer of bytes on the script heap, laid out as a list's typed array is (a HeapVec of
// std::uint8_t): copying the handle copies the reference, as assigning one does in Python.
// Indexing either gives an int; a value stored into a bytearray must be in range(256)
// (CPython's ValueError otherwise). Their shared methods are ByteMethods', over the bytes of
// a ByteView, which either converts to.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <cstdint>
#include <cstring>
#include <string>
#include <string_view>
#include <type_traits>
#include <vector>
#endif

#include "core.hpp"
#include "list.hpp"
#include "str.hpp"

SNAKEHEAD_EXPORT namespace snakehead {

// One heap object, immutable: the header, then the bytes and a NUL. No destructor and no
// finalizer.
struct BytesObject : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    std::size_t size = 0;
    BytesObject() = default;
#if UINTPTR_MAX > 0xFFFFFFFF
    // its hash, once something asked for it (0: not known); a literal's object, which is in read-only memory, keeps none
    static constexpr std::int64_t keeps_none = INT64_MIN;
    std::int64_t hash_ = 0;
#if defined(SNAKEHEAD_THREADS)
    SNAKEHEAD_INLINE std::int64_t kept_hash() const
    {
        const std::int64_t h = detail::word_ref(const_cast<std::int64_t&>(hash_)).load(std::memory_order_relaxed);
        return h == keeps_none ? 0 : h;
    }
    inline void keep_hash(std::int64_t h)
    {
        if (detail::word_ref(hash_).load(std::memory_order_relaxed) == 0)
            detail::word_ref(hash_).store(h, std::memory_order_relaxed);
    }
#else
    SNAKEHEAD_INLINE std::int64_t kept_hash() const { return hash_ == keeps_none ? 0 : hash_; }
    inline void keep_hash(std::int64_t h)
    {
        if (hash_ == 0)
            hash_ = h;
    }
#endif
    // one in static storage (a literal's, below)
    inline constexpr BytesObject(const GcType* type, std::size_t n) noexcept : Object(type), size(n), hash_(keeps_none) {}
#else
    inline std::int64_t kept_hash() const { return 0; }
    inline void keep_hash(std::int64_t) {}
    inline constexpr BytesObject(const GcType* type, std::size_t n) noexcept : Object(type), size(n) {}
#endif
    inline const unsigned char* data() const { return reinterpret_cast<const unsigned char*>(this + 1); }
    inline unsigned char* data() { return reinterpret_cast<unsigned char*>(this + 1); }
};

// A bytearray's object: its bytes in a block of the script heap, as a list keeps its elements.
struct ByteArrayObject : ContainerObject {
    static const GcType gc_type;
    static const Descriptor descriptor;
    detail::HeapVec<std::uint8_t, true> items;
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
    inline void hide() noexcept { items.hide(); }   // (promoted: HeapVec, Hides)
#endif
    bool lent = false;   // its bytes are lent (snakehead.ffi): no change of length while they are
    inline void trace_fields(Tracer& t) const { items.trace_buffer(t); }
};

namespace detail {
// One more (or, with -1, one fewer) buffer lent of o's bytes, a bytearray or an array: counted by its
// address, which alone is read when a buffer ends (the same collection may have freed o).
void count_lent(const Object* o, int change);
bool still_lent(const Object* o);
// Whether o's length is held by a buffer lent, asked under o's lock before a change of it; the
// BufferError is raised once the lock is let go (fault_lent)
template <class O>
SNAKEHEAD_INLINE bool held_fast(O* o)
{
    return o->lent && (o->lent = still_lent(o));
}
template <class O>
SNAKEHEAD_INLINE void lend(O* o)
{
    const LockedWrite hold(o);
    count_lent(o, 1);
    o->lent = true;
}
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_lent();   // BufferError
}  // namespace detail

// The bytes of a bytes or a bytearray, read for one call (a bytes-like argument).
struct ByteView {
    const unsigned char* data = nullptr;
    std::size_t size = 0;
    inline std::string_view view() const
    {
        return size == 0 ? std::string_view() : std::string_view(reinterpret_cast<const char*>(data), size);
    }
};

namespace detail {
SNAKEHEAD_INLINE bool is_byte(Int v) { return v.is_small() && static_cast<std::uint64_t>(v.value()) <= 255; }

// The byte an int is (a bytearray's store, append, `in`); false for one that is none, CPython's ValueError
// pending. bytes(xs) has a message of its own.
SNAKEHEAD_INLINE bool byte_fits(Int v, std::uint8_t& byte)
{
    if (!is_byte(v)) [[unlikely]] {
        raise_kind(FaultKind::ValueError, "byte must be in range(0, 256)");
        return false;
    }
    byte = static_cast<std::uint8_t>(v.value());
    return true;
}

// The methods' work, over the bytes (in bytes.cpp). Positions are adjusted as CPython's
// ADJUST_INDICES adjusts them; the results that are bytes come back as std::string.
std::int64_t bytes_find(std::string_view s, std::string_view part, Bound start, Bound end);
std::int64_t bytes_count(std::string_view s, std::string_view part, Bound start, Bound end);
bool bytes_startswith(std::string_view s, std::string_view part, Bound start, Bound end);
bool bytes_endswith(std::string_view s, std::string_view part, Bound start, Bound end);
std::string bytes_replace(std::string_view s, std::string_view old, std::string_view replacement, std::int64_t count);
std::string_view bytes_strip(std::string_view s, bool left, bool right);   // ASCII whitespace
std::string_view bytes_strip(std::string_view s, std::string_view chars, bool left, bool right);
std::string bytes_upper(std::string_view s);
std::string bytes_lower(std::string_view s);
str bytes_hex(std::string_view s);
// each byte outside `deleted`, through a table of 256 bytes or (null) as it is
std::string bytes_translate(std::string_view s, const char* table, std::string_view deleted);
std::string bytes_fromhex(std::string_view text);   // a str's UTF-8: ValueError at a non-hex digit
// The pieces of a split, one after the other: next() gives each, false after the last. (A walk, so that no list of them is kept.)
class ByteSplit {
public:
    inline ByteSplit(std::string_view s, std::int64_t maxsplit) : s_(s), left_(maxsplit), blanks_(true) {}   // on runs of ASCII whitespace
    inline ByteSplit(std::string_view s, std::string_view separator, std::int64_t maxsplit) : s_(s), by_(separator), left_(maxsplit), blanks_(false) {}
    bool next(std::string_view& piece);

private:
    std::string_view s_, by_;
    std::size_t from_ = 0;
    std::int64_t left_;   // the splits left (less than 0: any number)
    bool blanks_, done_ = false;
};
std::string bytes_repr(std::string_view s, bool array = false);   // b'...', as CPython writes it (array: inside bytearray())
str decode_utf8(std::string_view s);    // UnicodeDecodeError as CPython raises it
str decode_ascii(std::string_view s);
str decode_latin1(std::string_view s);
// b.decode(encoding, errors) with a codec named when the program runs: the name looked up
// as CPython's codec registry looks it up (LookupError for one not known), the error handler
// only when the codec meets an error ("strict", "ignore", "replace", "backslashreplace" and "surrogatepass" are
// applied; any other name is LookupError then), ValueError for an embedded NUL in either
str decode_named(std::string_view s, const str& encoding, const str& errors);
std::int64_t compare_bytes(std::string_view a, std::string_view b);
SNAKEHEAD_INLINE bool separator_ok(std::string_view separator)
{
    if (!separator.empty()) [[likely]]
        return true;
    raise_kind(FaultKind::ValueError, "empty separator");
    return false;
}
}  // namespace detail

class bytes;
// What a bytes and a bytearray share, the result of the same type as the receiver (Self, which
// gives view() and from(std::string_view)): CPython's methods of both.
template <class Self>
class ByteMethods {
public:
    // x in b: an int (ValueError if it is no byte) or a sequence of bytes
    SNAKEHEAD_INLINE bool contains(Int value) const
    {
        std::uint8_t b;
        return detail::byte_fits(value, b) && self().view().find(static_cast<char>(b)) != std::string_view::npos;
    }
    bool contains(ByteView part) const { return detail::bytes_find(self().view(), part.view(), nullptr, nullptr) >= 0; }

    Int find(ByteView part, Bound start = nullptr, Bound end = nullptr) const
    {
        return Int::fit(detail::bytes_find(self().view(), part.view(), start, end));
    }
    SNAKEHEAD_INLINE Int find(Int value, Bound start = nullptr, Bound end = nullptr) const
    {
        std::uint8_t b;
        if (!detail::byte_fits(value, b)) [[unlikely]]
            return 0;
        const char c = static_cast<char>(b);
        return Int::fit(detail::bytes_find(self().view(), std::string_view(&c, 1), start, end));
    }
    SNAKEHEAD_INLINE Int index(ByteView part, Bound start = nullptr, Bound end = nullptr) const { return found(find(part, start, end)); }
    SNAKEHEAD_INLINE Int index(Int value, Bound start = nullptr, Bound end = nullptr) const
    {
        std::uint8_t b;
        return detail::byte_fits(value, b) ? found(find(value, start, end)) : Int(0);
    }
    Int count(ByteView part, Bound start = nullptr, Bound end = nullptr) const
    {
        return Int::fit(detail::bytes_count(self().view(), part.view(), start, end));
    }
    SNAKEHEAD_INLINE Int count(Int value, Bound start = nullptr, Bound end = nullptr) const
    {
        std::uint8_t b;
        if (!detail::byte_fits(value, b)) [[unlikely]]
            return 0;
        const char c = static_cast<char>(b);
        return Int::fit(detail::bytes_count(self().view(), std::string_view(&c, 1), start, end));
    }
    bool startswith(ByteView part, Bound start = nullptr, Bound end = nullptr) const
    {
        return detail::bytes_startswith(self().view(), part.view(), start, end);
    }
    bool endswith(ByteView part, Bound start = nullptr, Bound end = nullptr) const
    {
        return detail::bytes_endswith(self().view(), part.view(), start, end);
    }

    Self replace(ByteView old, ByteView replacement, Int count = -1) const
    {
        std::int64_t most;
        if (!detail::value_fits(count, most)) [[unlikely]]
            return unfilled<Self>();
        return Self::replaced(self().view(), old.view(), replacement.view(), most);
    }
    Self strip() const { return Self::from(detail::bytes_strip(self().view(), true, true)); }
    Self lstrip() const { return Self::from(detail::bytes_strip(self().view(), true, false)); }
    Self rstrip() const { return Self::from(detail::bytes_strip(self().view(), false, true)); }
    Self strip(ByteView chars) const { return Self::from(detail::bytes_strip(self().view(), chars.view(), true, true)); }
    Self lstrip(ByteView chars) const { return Self::from(detail::bytes_strip(self().view(), chars.view(), true, false)); }
    Self rstrip(ByteView chars) const { return Self::from(detail::bytes_strip(self().view(), chars.view(), false, true)); }
    Self upper() const { return Self::cased(self().view(), true); }
    Self lower() const { return Self::cased(self().view(), false); }

    // translate(table), translate(table, deleted) and, delete_bytes(deleted), translate(None, deleted)
    SNAKEHEAD_RAISES SNAKEHEAD_INLINE Self translate(ByteView table, ByteView deleted = {}) const
    {
        if (table.size != 256) [[unlikely]]
            return raise_kind(FaultKind::ValueError, "translation table must be 256 characters long"), self();
        if (deleted.size == 0)
            return Self::mapped(self().view(), table.view().data());
        return Self::from(detail::bytes_translate(self().view(), table.view().data(), deleted.view()));
    }
    Self delete_bytes(ByteView deleted) const { return Self::from(detail::bytes_translate(self().view(), nullptr, deleted.view())); }

    // split() on runs of ASCII whitespace; split(sep), split(sep, maxsplit): an empty separator
    // is CPython's ValueError
    list<Self> split() const { return parts(detail::ByteSplit(self().view(), -1)); }
    SNAKEHEAD_INLINE list<Self> split(ByteView separator, Int maxsplit = -1) const
    {
        std::int64_t most;
        if (!detail::separator_ok(separator.view()) || !detail::value_fits(maxsplit, most)) [[unlikely]]
            return unfilled<list<Self>>();
        return parts(detail::ByteSplit(self().view(), separator.view(), most));
    }
    list<Self> split_whitespace(Int maxsplit) const
    {
        std::int64_t most;
        if (!detail::value_fits(maxsplit, most)) [[unlikely]]
            return unfilled<list<Self>>();
        return parts(detail::ByteSplit(self().view(), most));
    }

    // sep.join(parts) of bytes or bytearrays
    template <class P>
    Self join(const list<P>& given) const
    {
        const list<P> items = given.stable();
        const std::string_view sep = self().view();
        if constexpr (std::is_same_v<Self, bytes> && std::is_same_v<P, bytes>)
            return Self::joined(sep, items);
        std::string out;
        bool first = true;
        for (const P& x : items) {
            if (!first)
                out += sep;
            out += x.view();
            first = false;
        }
        return Self::from(out);
    }

    str hex() const
    {
        return detail::bytes_hex(self().view());
    }
    SNAKEHEAD_INLINE str decode_utf8() const
    {
        return detail::decode_utf8(self().view());
    }
    SNAKEHEAD_INLINE str decode_ascii() const
    {
        return detail::decode_ascii(self().view());
    }
    str decode_latin1() const { return detail::decode_latin1(self().view()); }
    SNAKEHEAD_INLINE str decode_named(const str& encoding, const str& errors) const
    {
        return detail::decode_named(self().view(), encoding, errors);
    }

    // b[start:stop] (bounds clamped as CPython does) and b[start:stop:step]
    Self slice(Int start, Int stop) const
    {
        const std::string_view s = self().view();
        const auto n = static_cast<std::int64_t>(s.size());
        const auto clamp = [n](std::int64_t i) {
            if (i < 0)
                i += n;
            return i < 0 ? 0 : (i > n ? n : i);
        };
        const std::int64_t a = clamp(start.clamped()), b = clamp(stop.clamped());
        return Self::from(a < b ? s.substr(static_cast<std::size_t>(a), static_cast<std::size_t>(b - a)) : std::string_view());
    }
    SNAKEHEAD_INLINE Self slice(Bound start, Bound stop, Int step) const
    {
        return step_ok(step) ? slice_stepped(start, stop, step) : unfilled<Self>();
    }
    Self slice_stepped(Bound start, Bound stop, Int step) const
    {
        const std::string_view s = self().view();
        const SliceRange r = slice_range(start, stop, step, static_cast<std::int64_t>(s.size()));
        std::string out;
        out.reserve(static_cast<std::size_t>(r.count));
        for (std::int64_t k = 0; k < r.count; ++k)
            out += s[static_cast<std::size_t>(r.start + k * r.step)];
        return Self::from(out);
    }

    list<Int> to_list() const   // list(b)
    {
        list<Int> out;
        for (const char c : self().view())
            out.append(static_cast<unsigned char>(c));
        return out;
    }

private:
    const Self& self() const { return *static_cast<const Self*>(this); }
    SNAKEHEAD_INLINE static Int found(Int i)
    {
        if (i.value() < 0) [[unlikely]]
            raise_kind(FaultKind::ValueError, "subsection not found");
        return i;
    }
    static list<Self> parts(detail::ByteSplit pieces)
    {
        list<Self> out;
        for (std::string_view p; pieces.next(p);)
            out.append(Self::from(p));
        return out;
    }
};

class bytes : public ByteMethods<bytes> {
public:
    inline constexpr bytes() : o_(nullptr) {}
    explicit bytes(std::string_view raw);   // a copy of these bytes
    inline explicit bytes(ByteView b) : bytes(b.view()) {}
    static inline bytes from(std::string_view raw) { return bytes(raw); }
    // each byte of raw as the table of 256 has it
    static bytes mapped(std::string_view raw, const char* table);
    // ... in upper or lower case; replace()'s and join()'s result: each written once, into the new object
    static bytes cased(std::string_view raw, bool upper);
    static bytes replaced(std::string_view raw, std::string_view old, std::string_view replacement, std::int64_t count);
    static bytes joined(std::string_view separator, const list<bytes>& items);

    // bytes(n), bytes(xs) of ints (CPython's ValueError for one that is no byte), bytes(b)
    SNAKEHEAD_INLINE static bytes of_count(Int n)
    {
        return make_count(n);
    }
    SNAKEHEAD_INLINE static bytes of_ints(const list<Int>& xs)
    {
        return make_ints(xs);
    }
    inline static bytes of_view(ByteView b) { return bytes(b); }
    SNAKEHEAD_INLINE static bytes fromhex(const str& text)
    {
        return bytes(detail::bytes_fromhex(text.view()));
    }

    inline std::string_view view() const
    {
        return o_ != nullptr ? std::string_view(reinterpret_cast<const char*>(o_->data()), o_->size) : std::string_view();
    }
    inline operator ByteView() const { return o_ != nullptr ? ByteView{o_->data(), o_->size} : ByteView{}; }
    // the bytes and a NUL, for a C API (snakehead.ffi's `char *`)
    inline const char* c_str() const { return o_ != nullptr ? reinterpret_cast<const char*>(o_->data()) : ""; }

    inline Int size() const { return Int::of_size(o_ != nullptr ? static_cast<std::size_t>(o_->size) : 0); }

    // b[i]: an int; negative indexes; IndexError past either end
    SNAKEHEAD_INLINE Int operator[](Int index) const
    {
        Int out;
        (void)item(index, out);
        return out;
    }
    template <class I>
    SNAKEHEAD_INLINE bool item(I index, Int& out) const   // (as list's)
    {
        const std::int64_t n = size().value();
        std::int64_t i;
        if (!detail::index_fits(index, i)) [[unlikely]]
            return false;
        if (i < 0)
            i += n;
        if (static_cast<std::uint64_t>(i) >= static_cast<std::uint64_t>(n)) [[unlikely]] {
            raise_kind(FaultKind::IndexError, "index out of range");
            return false;
        }
        out = unchecked(i);
        return true;
    }
    inline Int unchecked(std::int64_t i) const { return o_->data()[i]; }

    // for x in b: each byte as an int
    class iterator {
    public:
        iterator() = default;   // a generator's field, set before it is used
        inline iterator(BytesObject* o, std::size_t i) : o_(o), i_(i) {}
        inline Int operator*() const { return o_->data()[i_]; }
        inline iterator& operator++()
        {
            ++i_;
            return *this;
        }
        inline bool operator!=(const iterator&) const { return o_ != nullptr && i_ < o_->size; }
        inline void trace_fields(Tracer& t) const { t.edge(o_); }

    private:
        BytesObject* o_ = nullptr;
        std::size_t i_ = 0;
    };
    inline iterator begin() const { return {o_, 0}; }
    inline iterator end() const { return {o_, 0}; }

    inline void trace_fields(Tracer& t) const { t.edge(o_); }
    inline BytesObject* object() const { return o_; }
    BytesObject* object_or_empty() const;   // (of an empty one, which may have no object: one of no bytes, never written to)
    // a handle on an object (null: the empty bytes, as bytes() holds)
    inline static constexpr bytes of_object(BytesObject* o)
    {
        bytes b;
        b.o_ = o;
        return b;
    }

private:
    static bytes make_count(Int n);
    static bytes make_ints(const list<Int>& xs);
    BytesObject* o_;
};

namespace detail {
// The bytes of a literal as a template argument: an array of N - 1 bytes (they may be NULs) and
// the literal's own NUL.
template <std::size_t N>
struct ByteText {
    char text[N];
    inline consteval ByteText(const char (&s)[N])
    {
        for (std::size_t i = 0; i < N; i++)
            text[i] = s[i];
    }
    inline constexpr explicit ByteText(char c) requires (N == 2) : text{c, '\0'} {}
};
// A literal's object in static storage, laid out as new_bytes_object lays one out: outside every
// heap, so that the collector ignores it, as it does the one-character strs (str.cpp).
template <std::size_t N>
struct BytesConstant {
    BytesObject o;
    ByteText<N> text;   // right after the header (bytes_literal checks it)
};
template <ByteText Text>
inline constinit const BytesConstant<sizeof(Text.text)> bytes_constant{{&BytesObject::gc_type, sizeof(Text.text) - 1}, Text};
}  // namespace detail
inline BytesObject* bytes::object_or_empty() const { return o_ != nullptr ? o_ : const_cast<BytesObject*>(&detail::bytes_constant<"">.o); }

// b"...": the literal's one object, made when the program is compiled.
template <detail::ByteText Text>
inline bytes bytes_literal()
{
    constexpr std::size_t n = sizeof(Text.text);
    static_assert(sizeof(detail::BytesConstant<n>) == (sizeof(BytesObject) + n + alignof(BytesObject) - 1) / alignof(BytesObject) * alignof(BytesObject)
                      && alignof(detail::ByteText<n>) == 1,
                  "a literal's bytes are right after its header");
    if constexpr (n == 1)
        return bytes();
    else
        return bytes::of_object(const_cast<BytesObject*>(&detail::bytes_constant<Text>.o));
}

class bytearray : public ByteMethods<bytearray> {
public:
    inline bytearray() : o_(make<ByteArrayObject>()) {}
    // a handle on an object (null: a module variable not assigned yet, as list::of_object)
    // (not by a local: MSVC finds the constructor private where it evaluates this as a constant)
    inline static constexpr bytearray of_object(ByteArrayObject* o) { return bytearray(o, 0); }
    inline explicit bytearray(std::string_view raw) : o_(make<ByteArrayObject>())
    {
        const auto* p = reinterpret_cast<const std::uint8_t*>(raw.data());
        o_->items.assign(p, p + raw.size());
    }
    static inline bytearray from(std::string_view raw) { return bytearray(raw); }
    static inline bytearray mapped(std::string_view raw, const char* table) { return from(detail::bytes_translate(raw, table, {})); }
    static inline bytearray cased(std::string_view raw, bool upper) { return from(upper ? detail::bytes_upper(raw) : detail::bytes_lower(raw)); }
    static inline bytearray replaced(std::string_view raw, std::string_view old, std::string_view replacement, std::int64_t count)
    {
        return from(detail::bytes_replace(raw, old, replacement, count));
    }

    SNAKEHEAD_INLINE static bytearray of_count(Int n)
    {
        return make_count(n);
    }
    SNAKEHEAD_INLINE static bytearray of_ints(const list<Int>& xs)
    {
        return make_ints(xs);
    }
    inline static bytearray of_view(ByteView b) { return bytearray(b.view()); }
    SNAKEHEAD_INLINE static bytearray fromhex(const str& text)
    {
        return bytearray(detail::bytes_fromhex(text.view()));
    }

    // Each operation holds the bytearray's lock while it reads or changes it, as a list's does
    // (T7, in a program with threads). The bytes as a view: of a copy, when another thread may
    // change them (a heap object of this thread's, which nothing frees before the operation that
    // asked for the view is over).
    inline std::string_view view() const
    {
        const auto* items = &stable().o_->items;
        return items->empty() ? std::string_view() : std::string_view(reinterpret_cast<const char*>(items->begin()), items->size());
    }
    inline operator ByteView() const
    {
        const auto* items = &stable().o_->items;
        return ByteView{items->begin(), items->size()};
    }
    inline bytearray stable() const
    {
        if constexpr (atomic_operations)
            if (detail::shared_for_read(o_)) [[unlikely]] {
                bytearray out;
                const Locked hold(o_);
                out.o_->items.assign(o_->items.begin(), o_->items.end());
                return out;
            }
        return *this;
    }

    // (len(), b[i] and b[i] = v in place where the length shown says that they may be, and otherwise apart, which is right
    // of one that no other thread reaches as well: HeapVec, Hides)
    SNAKEHEAD_INLINE Int size() const
    {
        const std::size_t n = o_->items.shown_size();
        if constexpr (atomic_operations)
            if (n == 0) [[unlikely]]
                return Int::of_size(bytearray(*this).size_shared());
        return Int::of_size(n);
    }
    SNAKEHEAD_NOINLINE inline std::size_t size_shared() const
    {
        const LockedRead hold(o_);
        return o_->items.size();
    }

    SNAKEHEAD_INLINE Int operator[](Int index) const
    {
        Int out;
        (void)item(index, out);
        return out;
    }
    inline Int unchecked(std::int64_t i) const { return o_->items[static_cast<std::size_t>(i)]; }
    template <class I>
    SNAKEHEAD_INLINE bool item(I index, Int& out) const   // (as list's, and put() below)
    {
        std::int64_t given;
        if (!detail::index_fits(index, given)) [[unlikely]]
            return false;
        const std::int64_t i = shown_position(given);
        if (i >= 0) [[likely]] {
            out = o_->items[static_cast<std::size_t>(i)];
            return true;
        }
        std::uint8_t b = 0;
        if (!bytearray(*this).item_shared(given, b))   // (shared, or outside)
            return false;
        out = static_cast<std::int64_t>(b);
        return true;
    }
    SNAKEHEAD_NOINLINE inline bool item_shared(std::int64_t given, std::uint8_t& out) const
    {
        {
            const LockedRead hold(o_);
            const std::int64_t i = position(given);
            if (i >= 0) [[likely]] {
                out = o_->items[static_cast<std::size_t>(i)];
                return true;
            }
        }
        raise_kind(FaultKind::IndexError, "bytearray index out of range");
        return false;
    }
    template <class I>
    SNAKEHEAD_INLINE bool put(I index, Int value) const
    {
        std::int64_t given;
        if (!detail::index_fits(index, given)) [[unlikely]]
            return false;
        std::uint8_t b;   // (before the position, as CPython)
        if (!detail::byte_fits(value, b)) [[unlikely]]
            return false;
        const std::int64_t i = shown_position(given);
        if (i < 0) [[unlikely]]
            return bytearray(*this).put_shared(given, b);   // (shared, or outside)
        o_->items[static_cast<std::size_t>(i)] = b;
        return true;
    }
    SNAKEHEAD_NOINLINE inline bool put_shared(std::int64_t given, std::uint8_t b) const
    {
        {
            const LockedWrite hold(o_);
            const std::int64_t i = position(given);
            if (i >= 0) [[likely]] {
                o_->items[static_cast<std::size_t>(i)] = b;
                return true;
            }
        }
        raise_kind(FaultKind::IndexError, "bytearray index out of range");
        return false;
    }
    // b[i] = v: the index checked, then the byte (ValueError outside 0..255)
    SNAKEHEAD_INLINE void set(Int index, Int value) const
    {
        (void)put(index, value);
    }

    // A view's item (snakehead::views): the byte at i, or -1 where there is none (now); and one stored, whether there was
    SNAKEHEAD_INLINE std::int64_t at_or_none(std::int64_t i) const
    {
        if (static_cast<std::uint64_t>(i) < o_->items.shown_size()) [[likely]]
            return o_->items[static_cast<std::size_t>(i)];
        if constexpr (atomic_operations) {
            const LockedRead hold(o_);
            if (static_cast<std::uint64_t>(i) < o_->items.size())
                return o_->items[static_cast<std::size_t>(i)];
        }
        return -1;
    }
    // N bytes from i into `to` (a cast view's word), or from it: false where they are not all there. (No lock where the
    // bytes are shown: another thread's store may be seen in part, as in CPython without the GIL.)
    template <std::size_t N>
    SNAKEHEAD_INLINE bool load_if_there(std::int64_t i, unsigned char* to) const
    {
        if (static_cast<std::uint64_t>(i) + N <= o_->items.shown_size()) [[likely]] {
            std::memcpy(to, o_->items.begin() + i, N);
            return true;
        }
        if constexpr (atomic_operations) {
            const LockedRead hold(o_);
            if (static_cast<std::uint64_t>(i) + N <= o_->items.size()) {
                std::memcpy(to, o_->items.begin() + i, N);
                return true;
            }
        }
        return false;
    }
    template <std::size_t N>
    SNAKEHEAD_INLINE bool store_if_there(std::int64_t i, const unsigned char* from) const
    {
        if (static_cast<std::uint64_t>(i) + N <= o_->items.shown_size()) [[likely]] {
            std::memcpy(o_->items.begin() + i, from, N);
            return true;
        }
        if constexpr (atomic_operations) {
            const LockedWrite hold(o_);
            if (static_cast<std::uint64_t>(i) + N <= o_->items.size()) {
                std::memcpy(o_->items.begin() + i, from, N);
                return true;
            }
        }
        return false;
    }
    SNAKEHEAD_INLINE bool set_if_there(std::int64_t i, std::uint8_t b) const
    {
        if (static_cast<std::uint64_t>(i) < o_->items.shown_size()) [[likely]] {
            o_->items[static_cast<std::size_t>(i)] = b;
            return true;
        }
        if constexpr (atomic_operations) {
            const LockedWrite hold(o_);
            if (static_cast<std::uint64_t>(i) < o_->items.size()) {
                o_->items[static_cast<std::size_t>(i)] = b;
                return true;
            }
        }
        return false;
    }

    SNAKEHEAD_INLINE void append(Int value) const
    {
        std::uint8_t b;
        if (!detail::byte_fits(value, b)) [[unlikely]]
            return;
        {
            const LockedWrite hold(o_);
            if (!detail::held_fast(o_)) [[likely]] {
                o_->items.push_back(b);
                return;
            }
        }
        detail::raise_lent();
    }
    SNAKEHEAD_INLINE void extend(ByteView b) const
    {
        {
            const LockedWrite hold(o_);
            if (b.size == 0 || !detail::held_fast(o_)) [[likely]] {
                o_->items.insert(o_->items.end(), b.data, b.data + b.size);
                return;
            }
        }
        detail::raise_lent();
    }   // safe when b is this one
    SNAKEHEAD_INLINE void extend(const list<Int>& xs) const
    {
        const bytearray more = bytearray::of_ints(xs);
        if (!raised()) [[likely]]
            extend(more);
    }
    SNAKEHEAD_INLINE Int pop() const
    {
        bool lent = false;
        {
            const LockedWrite hold(o_);
            if (!o_->items.empty() && !(lent = detail::held_fast(o_))) [[likely]] {
                const Int v = o_->items.back();
                o_->items.pop_back();
                return v;
            }
        }
        if (lent)
            detail::raise_lent();
        else
            raise_kind(FaultKind::IndexError, "pop from empty bytearray");
        return 0;
    }
    SNAKEHEAD_INLINE Int pop(Int index) const
    {
        std::int64_t given;
        if (!detail::value_fits(index, given)) [[unlikely]]
            return 0;
        bool empty, lent = false;
        {
            const LockedWrite hold(o_);
            empty = o_->items.empty();
            const std::int64_t i = position(given);
            if (i >= 0 && !(lent = detail::held_fast(o_))) [[likely]] {
                const Int v = o_->items[static_cast<std::size_t>(i)];
                o_->items.erase(o_->items.begin() + i);
                return v;
            }
        }
        if (lent)
            detail::raise_lent();
        else
            raise_kind(FaultKind::IndexError, empty ? "pop from empty bytearray" : "pop index out of range");
        return 0;
    }
    // ba.insert(i, x): the index clamped, as CPython does
    SNAKEHEAD_INLINE void insert(Int index, Int value) const
    {
        std::int64_t i;
        std::uint8_t b;
        if (!detail::value_fits(index, i) || !detail::byte_fits(value, b)) [[unlikely]]
            return;
        {
            const LockedWrite hold(o_);
            if (!detail::held_fast(o_)) [[likely]] {
                const auto n = static_cast<std::int64_t>(o_->items.size());
                if (i < 0)
                    i = i + n < 0 ? 0 : i + n;
                i = i > n ? n : i;
                o_->items.insert(o_->items.begin() + i, b);
                return;
            }
        }
        detail::raise_lent();
    }
    SNAKEHEAD_INLINE void remove(Int value) const
    {
        std::uint8_t b;
        if (!detail::byte_fits(value, b)) [[unlikely]]
            return;
        bool lent = false;
        {
            const LockedWrite hold(o_);
            for (std::uint8_t* p = o_->items.begin(); p != o_->items.end(); ++p)
                if (*p == b) {
                    lent = detail::held_fast(o_);
                    if (lent)
                        break;
                    o_->items.erase(p);
                    return;
                }
        }
        if (lent)
            detail::raise_lent();
        else
            raise_kind(FaultKind::ValueError, "value not found in bytearray");
    }
    SNAKEHEAD_INLINE void clear() const
    {
        {
            const LockedWrite hold(o_);
            if (o_->items.empty() || !detail::held_fast(o_)) [[likely]] {
                o_->items.clear();
                return;
            }
        }
        detail::raise_lent();
    }
    // a buffer lent (snakehead.ffi): data() stays valid until unlend(), as the length stays
    inline void lend() const { detail::lend(o_); }
    inline void unlend() const { detail::count_lent(o_, -1); }
    inline std::uint8_t* data() const { return o_->items.begin(); }
    inline void reverse() const
    {
        const LockedWrite hold(o_);
        std::uint8_t* a = o_->items.begin();
        std::uint8_t* b = o_->items.end();
        while (a < b && a < --b) {
            const std::uint8_t t = *a;
            *a++ = *b;
            *b = t;
        }
    }
    inline bytearray copy() const { return bytearray(view()); }

    // del ba[i], del ba[a:b], del ba[a:b:c]
    SNAKEHEAD_INLINE void erase(Int index) const
    {
        std::int64_t given;
        if (!detail::index_fits(index, given)) [[unlikely]]
            return;
        bool lent = false;
        {
            const LockedWrite hold(o_);
            const std::int64_t i = position(given);
            if (i >= 0 && !(lent = detail::held_fast(o_))) [[likely]] {
                o_->items.erase(o_->items.begin() + i);
                return;
            }
        }
        if (lent)
            detail::raise_lent();
        else
            raise_kind(FaultKind::IndexError, "bytearray index out of range");
    }
    SNAKEHEAD_INLINE void erase_slice(Bound start, Bound stop) const
    {
        if (!erase_stepped(start, stop, 1)) [[unlikely]]
            detail::raise_lent();
    }
    SNAKEHEAD_INLINE void erase_slice(Bound start, Bound stop, Int step) const
    {
        if (step_ok(step) && !erase_stepped(start, stop, step)) [[unlikely]]
            detail::raise_lent();
    }
    // (false where a buffer lent holds the length; so does replace_slice)
    bool erase_stepped(Bound start, Bound stop, Int step) const;
    // ba[a:b] = b2 (any length), ba[a:b:c] = b2 (as many as the positions, or none, which
    // deletes them: ValueError otherwise)
    SNAKEHEAD_INLINE void set_slice(Bound start, Bound stop, ByteView values) const
    {
        if (!replace_slice(start, stop, 1, values)) [[unlikely]]
            detail::raise_lent();
    }
    SNAKEHEAD_INLINE void set_slice(Bound start, Bound stop, Int step, ByteView values) const
    {
        if (!step_ok(step)) [[unlikely]]
            return;
        if (step != Int(1)) {
            if (values.size == 0) {   // CPython deletes the positions (a list raises instead)
                erase_slice(start, stop, step);
                return;
            }
            const std::int64_t count = slice_range(start, stop, step, size().value()).count;
            if (static_cast<std::int64_t>(values.size) != count) [[unlikely]]
                return raise_built(FaultKind::ValueError, [&] { return extended_slice_message(static_cast<std::int64_t>(values.size), count); });
        }
        if (!replace_slice(start, stop, step, values)) [[unlikely]]
            detail::raise_lent();
    }

    // ba += b and ba *= n change the bytearray itself (other names for it see the change)
    friend SNAKEHEAD_INLINE const bytearray& operator+=(const bytearray& a, ByteView b)
    {
        a.extend(b);
        return a;
    }
    friend SNAKEHEAD_INLINE const bytearray& operator*=(const bytearray& a, Int n)
    {
        // SPEC.md 4.3: a MemoryError above 2**60 bytes (CPython's for a bytearray past 2**63 - 1 too)
        std::int64_t times;
        if (!detail::count_fits(n, times)) [[unlikely]]
            return a;
        std::uint64_t count = request_bytes(static_cast<std::size_t>(a.size().value()), times > 0 ? static_cast<std::uint64_t>(times) : 0);
        if (check_request(count, count) && !a.repeat(times, count)) [[unlikely]]
            detail::raise_lent();
        return a;
    }
    inline bool repeat(std::int64_t times, std::uint64_t count) const
    {
        const bytearray& a = *this;
        const LockedWrite hold(a.o_);
        // (what it holds now: another thread's append may have come after the check)
        const std::string copy(reinterpret_cast<const char*>(a.o_->items.begin()), a.o_->items.size());
        if constexpr (atomic_operations)
            count = copy.size() * static_cast<std::uint64_t>(times > 0 ? times : 0);
        if (count != copy.size() && detail::held_fast(a.o_))
            return false;
        a.o_->items.clear();
        a.o_->items.reserve(static_cast<std::size_t>(count));
        if (count == 0)
            return true;
        for (std::int64_t k = 0; k < times; ++k)
            a.o_->items.insert(a.o_->items.end(), reinterpret_cast<const std::uint8_t*>(copy.data()),
                               reinterpret_cast<const std::uint8_t*>(copy.data()) + copy.size());
        return true;
    }

    // for x in ba: by index, rereading the length each step, as CPython does
    class iterator {
    public:
        iterator() = default;
        inline iterator(ByteArrayObject* o, std::size_t i) : o_(o), i_(i) {}
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
        // (the test and the read are one operation, as a list's)
        inline Int operator*() const { return at_; }
        inline iterator& operator++()
        {
            ++i_;
            return *this;
        }
        inline bool operator!=(const iterator&)
        {
            if (i_ < o_->items.shown_size()) [[likely]] {
                at_ = o_->items[i_];
                return true;
            }
            const Locked hold(o_);
            if (i_ >= o_->items.size())
                return false;
            at_ = o_->items[i_];
            return true;
        }
        inline void trace_fields(Tracer& t) const { t.edge(o_); }

    private:
        std::uint8_t at_ = 0;
#else
        inline Int operator*() const { return o_->items[i_]; }
        inline iterator& operator++()
        {
            ++i_;
            return *this;
        }
        inline bool operator!=(const iterator&) const { return i_ < o_->items.size(); }
        inline void trace_fields(Tracer& t) const { t.edge(o_); }

    private:
#endif
        ByteArrayObject* o_ = nullptr;
        std::size_t i_ = 0;
    };
    inline iterator begin() const { return {o_, 0}; }
    inline iterator end() const { return {o_, 0}; }

    inline void trace_fields(Tracer& t) const { t.edge(o_); }
    inline ByteArrayObject* object() const { return o_; }

private:
    inline constexpr bytearray(ByteArrayObject* o, int) : o_(o) {}
    static bytearray make_count(Int n);
    static bytearray make_ints(const list<Int>& xs);
    static std::string extended_slice_message(std::int64_t given, std::int64_t positions);
    bool replace_slice(Bound start, Bound stop, Int step, ByteView values) const;
    // the place index names, or -1 (the bytearray's lock held)
    SNAKEHEAD_INLINE std::int64_t position(std::int64_t i) const { return position_in(i, o_->items.size()); }
    // the same by the length shown: -1 of a shared one
    SNAKEHEAD_INLINE std::int64_t shown_position(std::int64_t i) const { return position_in(i, o_->items.shown_size()); }
    SNAKEHEAD_INLINE static std::int64_t position_in(std::int64_t i, std::size_t size)
    {
        const auto n = static_cast<std::int64_t>(size);
        if (i < 0)
            i += n;
        return static_cast<std::uint64_t>(i) < static_cast<std::uint64_t>(n) ? i : -1;
    }
    ByteArrayObject* o_;
};

template <class T>
inline constexpr bool is_byte_seq = std::is_same_v<T, bytes> || std::is_same_v<T, bytearray>;

// len(b)
inline Int len(const bytes& b) { return b.size(); }
inline Int len(const bytearray& b) { return b.size(); }

// Comparison byte by byte, a bytes and a bytearray alike (b"a" == bytearray(b"a")). By compare():
// MSVC's module form does not find std::string_view's operators from a module that does not include
// its header
template <class A, class B>
    requires(is_byte_seq<A> && is_byte_seq<B>)
inline bool operator==(const A& a, const B& b) { return a.view().size() == b.view().size() && a.view().compare(b.view()) == 0; }
template <class A, class B>
    requires(is_byte_seq<A> && is_byte_seq<B>)
inline bool operator!=(const A& a, const B& b) { return !(a == b); }
template <class A, class B>
    requires(is_byte_seq<A> && is_byte_seq<B>)
inline bool operator<(const A& a, const B& b) { return detail::compare_bytes(a.view(), b.view()) < 0; }
template <class A, class B>
    requires(is_byte_seq<A> && is_byte_seq<B>)
inline bool operator<=(const A& a, const B& b) { return detail::compare_bytes(a.view(), b.view()) <= 0; }
template <class A, class B>
    requires(is_byte_seq<A> && is_byte_seq<B>)
inline bool operator>(const A& a, const B& b) { return detail::compare_bytes(a.view(), b.view()) > 0; }
template <class A, class B>
    requires(is_byte_seq<A> && is_byte_seq<B>)
inline bool operator>=(const A& a, const B& b) { return detail::compare_bytes(a.view(), b.view()) >= 0; }

namespace detail {
// a + b of two bytes, as one object of the result's size with the bytes copied straight into it
bytes concat_bytes(std::string_view a, std::string_view b);
}
// a + b: of the left operand's type; a * n and n * a (n < 0 gives an empty one)
template <class A, class B>
    requires(is_byte_seq<A> && is_byte_seq<B>)
A operator+(const A& a, const B& b)
{
    if constexpr (std::is_same_v<A, bytes>)
        return detail::concat_bytes(a.view(), b.view());
    else {
        std::string out(a.view());
        out += b.view();
        return A::from(out);
    }
}
namespace detail {
// b * n (of_bytes) and ba * n: SPEC.md 4.3's memory rule, its error left pending
std::string repeat_bytes(std::string_view s, Int times, bool of_bytes);
}
template <class A>
    requires is_byte_seq<A>
SNAKEHEAD_INLINE A operator*(const A& a, Int times)
{
    return A::from(detail::repeat_bytes(a.view(), times, std::is_same_v<A, bytes>));
}
template <class A>
    requires is_byte_seq<A>
SNAKEHEAD_INLINE A operator*(Int times, const A& a)
{
    return a * times;
}
// b += x and b *= n of a bytes: a new bytes in b (a bytes is immutable)
template <class B>
    requires is_byte_seq<B>
bytes& operator+=(bytes& a, const B& b)
{
    a = a + b;
    return a;
}
SNAKEHEAD_INLINE bytes& operator*=(bytes& a, Int times)
{
    a = a * times;
    return a;
}

// s.encode(...), bytes(s, encoding), bytearray(s, encoding): UnicodeEncodeError as CPython
// raises it (a lone surrogate in UTF-8, a code point beyond the codec's range)
namespace detail {
bytes encode_utf8(const str& s);
bytes encode_ascii(const str& s);
bytes encode_latin1(const str& s);
}
SNAKEHEAD_INLINE bytes encode_utf8(const str& s)
{
    return detail::encode_utf8(s);
}
SNAKEHEAD_INLINE bytes encode_ascii(const str& s)
{
    return detail::encode_ascii(s);
}
SNAKEHEAD_INLINE bytes encode_latin1(const str& s)
{
    return detail::encode_latin1(s);
}
// s.encode(encoding, errors), bytes(s, encoding, errors), bytearray(...) with a codec named when
// the program runs, as decode_named looks it up
namespace detail {
bytes encode_named(const str& s, const str& encoding, const str& errors);
}
SNAKEHEAD_INLINE bytes encode_named(const str& s, const str& encoding, const str& errors)
{
    return detail::encode_named(s, encoding, errors);
}

// repr(b): b'...' and bytearray(b'...'), as CPython writes them; print shows the same
str repr(const bytes& b);
str repr(const bytearray& b);
std::string to_text(const bytes& b);
std::string to_text(const bytearray& b);
inline std::string repr_text(const bytes& b) { return to_text(b); }
inline std::string repr_text(const bytearray& b) { return to_text(b); }

// hash(b) as CPython's (SipHash-1-3 of the bytes with the process's secret), and a bytes as a dict
// key (snk_hash_key_bytes, as a str) or set element
Int hash_bytes(const bytes& b);
std::uint64_t hash_key(const bytes& b);
inline bool key_equal(const bytes& a, const bytes& b) { return a.view().compare(b.view()) == 0; }
namespace detail {
template <>
inline constexpr bool key_runs_code<bytes> = false;
}  // namespace detail


// id(ba) of a bytearray: its object's identity number (builtins.hpp, id_of)
inline Int id_of(const bytearray& b)
{
    std::uint64_t n = 0;
    const snakehead::gc::Status status = object_identity(b.object(), &n);
    if (status != snakehead::gc::Status::ok) [[unlikely]]
        gc_failed(status);
    return Int::fit(static_cast<std::int64_t>(n));
}

// UnicodeDecodeError's and UnicodeEncodeError's own attributes (exceptions.hpp, UnicodeError): what
// the codec that raised it set, or the five arguments a script made it with (any.hpp,
// detail::unicode_error_of_args). One made otherwise (a subclass's constructor, arguments of other
// types) has none: reading them raises TypeError.
namespace detail {
SNAKEHEAD_COLD void unicode_error_unset();
SNAKEHEAD_INLINE const UnicodeError* unicode_error(const UnicodeError* e)
{
    if (!e->filled_) [[unlikely]]
        unicode_error_unset();
    return e;
}
}  // namespace detail
inline str unicode_error_encoding(const UnicodeError* e)
{
    return str::of_object(static_cast<StrObject*>(detail::unicode_error(e)->encoding_));
}
inline str unicode_error_reason(const UnicodeError* e)
{
    return str::of_object(static_cast<StrObject*>(detail::unicode_error(e)->reason_));
}
inline Int unicode_error_start(const UnicodeError* e) { return Int::fit(detail::unicode_error(e)->start_); }
inline Int unicode_error_end(const UnicodeError* e) { return Int::fit(detail::unicode_error(e)->end_); }
inline bytes unicode_error_decode_object(const UnicodeError* e)
{
    return bytes::of_object(static_cast<BytesObject*>(detail::unicode_error(e)->object_));
}
inline str unicode_error_encode_object(const UnicodeError* e)
{
    return str::of_object(static_cast<StrObject*>(detail::unicode_error(e)->object_));
}

// What sys.stdout.buffer and sys.stderr.buffer write ([which]: 1 or 2; stdlib/io.py)
// (their results: 0, or a negative errno)
Int write_output(Int which, const bytes& data);
Int flush_output(Int which);
// sys.stdout.reconfigure(line_buffering=...), for print() too. (The errors' output goes out at once in any case.)
void output_lines(Int which, bool on);
// contextlib.redirect_stdout and redirect_stderr (stdlib/io.py): what is printed to the output `which` (1 or 2) is kept
// for the object with that number (open_kept_output gives one), or goes to the other output (-1 or -2), from
// push_output to pop_output; the last one pushed counts. take_kept_output: what was kept since it was asked last.
Int open_kept_output();
void close_kept_output(Int number);
str take_kept_output(Int number);
void push_output(Int which, Int to);
void pop_output(Int which, Int to);
// n.to_bytes(length, byteorder, signed=...): CPython's errors, pending (bytes.cpp)
SNAKEHEAD_RAISES bytes int_to_bytes(Int n, Int length, const str& byteorder, bool is_signed);
// int.from_bytes(b, byteorder, signed=...): ValueError for another byteorder
SNAKEHEAD_RAISES Int int_from_bytes(ByteView b, const str& byteorder, bool is_signed);
// n bytes that the caller writes, all those it keeps (stdlib/io.py's reads)
bytes unset_bytes(const Int& n);
namespace own {
// The value r of a call that was given the text t, a temporary of the generated code's that nothing else holds and the call
// has not kept: t's memory given back where it is large (compiler/ocaml/src/lower/eager.ml). An error may hold it.
template <class T, class R>
SNAKEHEAD_INLINE R spent(const T& t, R r)
{
    if (t.view().size() >= 2048 && !raised()) [[unlikely]]
        snakehead::gc::release(t.object());
    return r;
}
}  // namespace own
void put_bytes(const bytearray& to, const bytes& from, const Int& start, const Int& n);   // from[start:start + n] over to's first bytes, as many as fit
void give_back(const bytes& b);   // b's memory, which nothing refers to any more (a small one is left to the collector)

namespace binascii {   // the loops of stdlib/binascii.py (bytes.cpp)
bytes hex_text(const bytes& data);
// the bytes of the pairs of hexadecimal digits before the first that is none
bytes hex_data(const bytes& text);
bytes qp_data(const bytes& data, bool header);
bytes qp_text(const bytes& data, bool quotetabs, bool istext, bool header);
// data as Base64 text, "=" at its end and a line's end with [newline]
bytes base64_text(const bytes& data, bool newline);
// the bytes of the groups of four characters of the alphabet that text begins with, before the first group with any other
bytes base64_data(const bytes& text);
}  // namespace binascii
// bytes.maketrans(from, to): the table of 256 bytes that translate() takes
SNAKEHEAD_RAISES SNAKEHEAD_INLINE bytes bytes_maketrans(ByteView from, ByteView to)
{
    if (from.size != to.size) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "maketrans arguments must have same length"), bytes();
    char table[256];
    for (int i = 0; i < 256; ++i)
        table[i] = static_cast<char>(i);
    for (std::size_t i = 0; i < from.size; ++i)
        table[from.data[i]] = static_cast<char>(to.data[i]);
    return bytes(std::string(table, sizeof table));
}

}  // namespace snakehead
