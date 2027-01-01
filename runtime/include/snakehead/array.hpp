// SPDX-License-Identifier: MIT AND PSF-2.0
// snakehead::array<T>: array.array, its elements side by side in a block of the script heap, as a
// bytearray's bytes are, so that a C API, struct and bytes() take them as they are. T is the
// element's type in the language (Int for b B h H i I l L q Q, double for f d); the typecode,
// and so the width, is the object's own. A handle: copying it copies the reference.
//
// The typecodes' ranges and the messages are CPython 3.14's Modules/arraymodule.c. Copyright (c)
// 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License Agreement, with
// the rest of CPython's LICENSE (snakehead/runtime/LICENSE-CPYTHON). Changes: C++ over a byte
// vector; no 'u' and 'w'.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <bit>
#include <cstdint>
#include <cstring>
#include <string>
#include <string_view>
#include <type_traits>
#endif

#include "bytes.hpp"
#include "list.hpp"
#include "str.hpp"

SNAKEHEAD_EXPORT namespace snakehead {

struct ArrayObject : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    detail::HeapVec<std::uint8_t> items;
    bool lent = false;           // its buffer is lent (detail::lend): no change of length meanwhile
    char code = 'b';
    std::uint8_t shift = 0;      // an element is 1 << shift bytes
    inline void trace_fields(Tracer& t) const { items.trace_buffer(t); }
    // (its lock held, or no other thread has it)
    SNAKEHEAD_INLINE std::int64_t count() const { return static_cast<std::int64_t>(items.size() >> shift); }
};

namespace detail {
// log2 of a typecode's width ('l' and 'L' are the C long's, as CPython's)
SNAKEHEAD_INLINE constexpr std::uint8_t array_shift(char code)
{
    switch (code) {
    case 'b': case 'B': return 0;
    case 'h': case 'H': return 1;
    case 'i': case 'I': case 'f': return 2;
    case 'l': case 'L': return sizeof(long) == 8 ? 3 : 2;
    default: return 3;
    }
}
// the two's complement bits of an int of -2**63 to 2**64 - 1
SNAKEHEAD_INLINE std::uint64_t int_bits_u64(Int value)
{
    if (value < Int(0) || value <= INT64_MAX)
        return static_cast<std::uint64_t>(value.value());
    return static_cast<std::uint64_t>((value - Int::wrapped(INT64_MAX) - Int(1)).value()) + (std::uint64_t{1} << 63);
}
// CPython's OverflowError for an int the typecode cannot hold, or null
const char* array_range_error(char code, Int value);

// Why an operation on an array did nothing, or null: found under the array's lock, raised once that is
// let go
struct ArrayFault {
    const char* why = nullptr;
    FaultKind kind = FaultKind::BufferError;
};
inline constexpr ArrayFault array_is_lent{"cannot resize an array that is exporting buffers", FaultKind::BufferError};
SNAKEHEAD_INLINE void raise_array_fault(const ArrayFault& f)
{
    if (f.why != nullptr) [[unlikely]]
        raise_kind(f.kind, f.why);
}

// An element's bits: an int sign-extended or zero-extended to 64 bits, a float's or a double's own.
SNAKEHEAD_INLINE std::uint64_t array_load(const ArrayObject* o, std::int64_t i)
{
    const std::uint8_t* p = o->items.begin();
    const auto as = [&]<class U>(U v) {
        std::memcpy(&v, p + i * static_cast<std::int64_t>(sizeof(U)), sizeof(U));
        return v;
    };
    switch (o->code) {
    case 'b': return static_cast<std::uint64_t>(std::int64_t{as(std::int8_t{})});
    case 'B': return as(std::uint8_t{});
    case 'h': return static_cast<std::uint64_t>(std::int64_t{as(std::int16_t{})});
    case 'H': return as(std::uint16_t{});
    case 'i': return static_cast<std::uint64_t>(std::int64_t{as(std::int32_t{})});
    case 'I': case 'f': return as(std::uint32_t{});
    case 'l': return static_cast<std::uint64_t>(std::int64_t{as(long{})});
    case 'L': return as(static_cast<unsigned long>(0));
    default: return as(std::uint64_t{});
    }
}
// The same where the program knows what the elements are (T): most often of eight bytes, and a float's or a double's alone
template <class T>
SNAKEHEAD_INLINE std::uint64_t array_load_as(const ArrayObject* o, std::int64_t i)
{
    if (o->shift == 3) [[likely]] {
        std::uint64_t bits;
        std::memcpy(&bits, o->items.begin() + i * 8, 8);
        return bits;
    }
    if constexpr (std::is_same_v<T, double>) {
        std::uint32_t bits;
        std::memcpy(&bits, o->items.begin() + i * 4, 4);
        return bits;
    } else {
        return array_load(o, i);
    }
}
SNAKEHEAD_INLINE void array_save(std::uint8_t* p, std::uint8_t shift, std::int64_t i, std::uint64_t bits)
{
    if (shift == 3) [[likely]] {
        std::memcpy(p + i * 8, &bits, 8);
        return;
    }
    switch (shift) {
    case 0: p[i] = static_cast<std::uint8_t>(bits); break;
    case 1: { const auto v = static_cast<std::uint16_t>(bits); std::memcpy(p + i * 2, &v, 2); break; }
    default: { const auto v = static_cast<std::uint32_t>(bits); std::memcpy(p + i * 4, &v, 4); }
    }
}
// A value from its bits
template <class T>
SNAKEHEAD_INLINE T array_value(char code, std::uint64_t bits)
{
    if constexpr (std::is_same_v<T, double>) {
        if (code == 'f')
            return static_cast<double>(std::bit_cast<float>(static_cast<std::uint32_t>(bits)));
        return std::bit_cast<double>(bits);
    } else {
        return code == 'Q' || code == 'L' ? Int::from_u64(bits) : Int::fit(static_cast<std::int64_t>(bits));
    }
}
// The bits of a value; what it cannot hold is reported in `f`
SNAKEHEAD_INLINE std::uint64_t array_bits(char code, double v, ArrayFault&)
{
    return code == 'f' ? std::bit_cast<std::uint32_t>(static_cast<float>(v)) : std::bit_cast<std::uint64_t>(v);
}
SNAKEHEAD_INLINE std::uint64_t array_bits(char code, Int v, ArrayFault& f)
{
    if (v.is_small()) [[likely]] {
        const std::int64_t x = v.value();
        bool fits = true;
        switch (code) {
        case 'b': fits = x == static_cast<std::int8_t>(x); break;
        case 'B': fits = x == static_cast<std::uint8_t>(x); break;
        case 'h': fits = x == static_cast<std::int16_t>(x); break;
        case 'H': fits = x == static_cast<std::uint16_t>(x); break;
        case 'i': fits = x == static_cast<std::int32_t>(x); break;
        case 'I': fits = x == static_cast<std::int64_t>(static_cast<std::uint32_t>(x)); break;
        case 'l': fits = x == static_cast<long>(x); break;
        case 'L': fits = x >= 0 && static_cast<std::uint64_t>(x) == static_cast<unsigned long>(x); break;
        case 'q': break;
        default: fits = x >= 0;
        }
        if (fits) [[likely]]
            return static_cast<std::uint64_t>(x);
    }
    if (const char* why = array_range_error(code, v)) [[unlikely]] {
        f = {why, FaultKind::OverflowError};
        return 0;
    }
    return int_bits_u64(v);
}

ArrayObject* array_make(char code);
// The operations on the bytes, alike for every typecode: under the array's lock (array.cpp)
ArrayObject* array_copy(const ArrayObject* o);
ArrayFault array_append_bytes(ArrayObject* o, const std::uint8_t* p, std::size_t n);
ArrayFault array_extend_with(ArrayObject* o, const ArrayObject* from);
ArrayFault array_insert(ArrayObject* o, std::int64_t at, std::uint64_t bits);
ArrayFault array_take(ArrayObject* o, std::int64_t at, std::uint64_t& bits);   // pop()
ArrayFault array_erase(ArrayObject* o, std::int64_t at);
ArrayFault array_erase_slice(ArrayObject* o, Bound lo, Bound hi, Int step);
ArrayObject* array_slice(const ArrayObject* o, Bound lo, Bound hi, Int step);
// (given and wanted: the lengths of an extended slice's ValueError, whose `why` is empty)
ArrayFault array_set_slice(ArrayObject* o, Bound lo, Bound hi, Int step, const ArrayObject* values, std::int64_t& given, std::int64_t& wanted);
ArrayFault array_clear(ArrayObject* o);
ArrayFault array_repeat(ArrayObject* o, std::int64_t times);
void array_reverse(ArrayObject* o);
void array_byteswap(ArrayObject* o);
std::string array_text(const ArrayObject* o);
std::string array_slice_message(std::int64_t given, std::int64_t wanted);
}  // namespace detail

template <class T>
class array {
    static_assert(std::is_same_v<T, Int> || std::is_same_v<T, double>);

public:
    inline constexpr array() : o_(nullptr) {}
    // array(code): empty (the compiler has checked the typecode against T)
    static inline array of_code(char code) { return array(detail::array_make(code), 0); }
    static inline constexpr array of_object(ArrayObject* o) { return array(o, 0); }
    // array(code, xs)
    SNAKEHEAD_INLINE static array of_list(char code, const list<T>& xs)
    {
        array a = of_code(code);
        a.extend(xs);
        return a;
    }
    // array(code, b) of a bytes or a bytearray: the bytes as they are
    SNAKEHEAD_INLINE static array of_bytes(char code, ByteView b)
    {
        array a = of_code(code);
        a.frombytes(b);
        return a;
    }

    inline Int size() const
    {
        const Locked hold(o_);
        return Int(o_->count());
    }
    inline Int itemsize() const { return Int(std::int64_t{1} << o_->shift); }
    inline str typecode() const { return str(std::string_view(&o_->code, 1)); }

    // the element at a position already checked
    SNAKEHEAD_INLINE T unchecked(std::int64_t i) const { return detail::array_value<T>(o_->code, detail::array_load_as<T>(o_, i)); }
    SNAKEHEAD_INLINE T operator[](Int index) const
    {
        T out{};
        (void)item(index, out);
        return out;
    }
    template <class I>
    SNAKEHEAD_INLINE bool item(I index, T& out) const   // (as list's, and put() below)
    {
        std::int64_t given;
        if (!detail::index_fits(index, given)) [[unlikely]]
            return false;
        bool there = false;
        std::uint64_t bits = 0;
        {
            const Locked hold(o_);
            there = position(given);
            if (there) [[likely]]
                bits = detail::array_load_as<T>(o_, given);
        }
        if (!there) [[unlikely]] {
            raise_kind(FaultKind::IndexError, "array index out of range");
            return false;
        }
        out = detail::array_value<T>(o_->code, bits);
        return true;
    }
    template <class I>
    SNAKEHEAD_INLINE bool put(I index, T value) const
    {
        std::int64_t given;
        if (!detail::index_fits(index, given)) [[unlikely]]
            return false;
        detail::ArrayFault f;
        const std::uint64_t bits = detail::array_bits(o_->code, value, f);
        bool there = false;
        {
            const LockedWrite hold(o_);
            there = position(given);
            if (there && f.why == nullptr) [[likely]]
                detail::array_save(o_->items.begin(), o_->shift, given, bits);
        }
        if (!there) [[unlikely]]
            f = {"array assignment index out of range", FaultKind::IndexError};
        if (f.why != nullptr) [[unlikely]]
            raise_kind(f.kind, f.why);
        return f.why == nullptr;
    }
    // a[i] = v: the index checked, then the value
    SNAKEHEAD_INLINE void set(Int index, T value) const
    {
        (void)put(index, value);
    }

    SNAKEHEAD_INLINE void append(T value) const
    {
        detail::ArrayFault f;
        const std::uint64_t bits = detail::array_bits(o_->code, value, f);
        if (f.why == nullptr) [[likely]] {
            std::uint8_t raw[8];
            detail::array_save(raw, o_->shift, 0, bits);
            const LockedWrite hold(o_);
            if (detail::held_fast(o_)) [[unlikely]]
                f = detail::array_is_lent;
            else
                o_->items.insert(o_->items.end(), raw, raw + (std::size_t{1} << o_->shift));
        }
        detail::raise_array_fault(f);
    }
    // a list's items (array(code, xs) too), a chunk at a time: what comes before a value that does not
    // fit stays, as CPython appends one by one
    SNAKEHEAD_INLINE void extend(const list<T>& xs) const { detail::raise_array_fault(extend_(xs)); }
    // extend(a) of another array: of the same typecode (a's own too)
    SNAKEHEAD_INLINE void extend(const array& a) const { detail::raise_array_fault(detail::array_extend_with(o_, a.o_)); }
    SNAKEHEAD_INLINE void frombytes(ByteView b) const
    {
        if (b.size % (std::size_t{1} << o_->shift) != 0) [[unlikely]]
            return raise_kind(FaultKind::ValueError, "bytes length not a multiple of item size");
        detail::raise_array_fault(detail::array_append_bytes(o_, b.data, b.size));
    }
    inline bytes tobytes() const { return bytes(view()); }
    inline list<T> tolist() const
    {
        const array a = stable();
        const std::int64_t n = a.o_->count();
        list<T> out;
        for (std::int64_t i = 0; i < n; ++i)
            out.append(a.unchecked(i));
        return out;
    }

    SNAKEHEAD_INLINE T pop() const { return pop(Int(-1)); }
    SNAKEHEAD_INLINE T pop(Int index) const
    {
        std::int64_t at;
        if (!detail::index_fits(index, at)) [[unlikely]]
            return T{};
        std::uint64_t bits = 0;
        detail::raise_array_fault(detail::array_take(o_, at, bits));
        return detail::array_value<T>(o_->code, bits);
    }
    SNAKEHEAD_INLINE void insert(Int index, T value) const
    {
        std::int64_t at;
        if (!detail::index_fits(index, at)) [[unlikely]]
            return;
        detail::ArrayFault f;
        const std::uint64_t bits = detail::array_bits(o_->code, value, f);
        if (f.why == nullptr) [[likely]]
            f = detail::array_insert(o_, at, bits);
        detail::raise_array_fault(f);
    }
    SNAKEHEAD_INLINE void remove(T value) const
    {
        const std::int64_t at = find(value, 0, INT64_MAX);
        if (at < 0) [[unlikely]]
            return raise_kind(FaultKind::ValueError, "array.remove(x): x not in array");
        detail::raise_array_fault(detail::array_erase(o_, at));
    }
    SNAKEHEAD_INLINE Int index(T value, Int start = Int(0), Int stop = Int(detail::word_max)) const
    {
        const std::int64_t at = find(value, start.clamped(), stop.clamped());
        if (at < 0) [[unlikely]]
            raise_kind(FaultKind::ValueError, "array.index(x): x not in array");
        return Int(at);
    }
    inline Int count(T value) const
    {
        const array a = stable();
        std::int64_t c = 0;
        for (std::int64_t i = 0, n = a.o_->count(); i < n; ++i)
            c += a.unchecked(i) == value ? 1 : 0;
        return Int(c);
    }
    inline bool contains(T value) const { return find(value, 0, INT64_MAX) >= 0; }
    inline void reverse() const { detail::array_reverse(o_); }
    inline void byteswap() const { detail::array_byteswap(o_); }
    SNAKEHEAD_INLINE void clear() const { detail::raise_array_fault(detail::array_clear(o_)); }
    inline array copy() const { return array(detail::array_copy(o_), 0); }

    // a[lo:hi], a[lo:hi:step], and their assignment (an array of the same typecode) and deletion
    inline array slice(Bound lo, Bound hi) const { return array(detail::array_slice(o_, lo, hi, 1), 0); }
    SNAKEHEAD_INLINE array slice(Bound lo, Bound hi, Int step) const
    {
        return step_ok(step) ? array(detail::array_slice(o_, lo, hi, step), 0) : array();
    }
    SNAKEHEAD_INLINE void set_slice(Bound lo, Bound hi, const array& values) const { set_slice(lo, hi, Int(1), values); }
    SNAKEHEAD_INLINE void set_slice(Bound lo, Bound hi, Int step, const array& values) const
    {
        if (!step_ok(step)) [[unlikely]]
            return;
        std::int64_t given = 0, wanted = 0;
        const detail::ArrayFault f = detail::array_set_slice(o_, lo, hi, step, values.o_, given, wanted);
        if (f.why != nullptr) [[unlikely]] {
            if (f.kind == FaultKind::ValueError)
                raise_built(FaultKind::ValueError, [&] { return detail::array_slice_message(given, wanted); });
            else
                raise_kind(f.kind, f.why);
        }
    }
    SNAKEHEAD_INLINE void erase(Int index) const
    {
        if (std::int64_t at; detail::index_fits(index, at)) [[likely]]
            detail::raise_array_fault(detail::array_erase(o_, at));
    }
    SNAKEHEAD_INLINE void erase_slice(Bound lo, Bound hi) const { detail::raise_array_fault(detail::array_erase_slice(o_, lo, hi, 1)); }
    SNAKEHEAD_INLINE void erase_slice(Bound lo, Bound hi, Int step) const
    {
        if (step_ok(step)) [[likely]]
            detail::raise_array_fault(detail::array_erase_slice(o_, lo, hi, step));
    }

    // a + b and a * n make a new array; a += b and a *= n change a itself (an alias sees it)
    friend SNAKEHEAD_INLINE array operator+(const array& a, const array& b)
    {
        if (a.o_->code != b.o_->code) [[unlikely]]
            return raise_kind(FaultKind::TypeError, "bad argument type for built-in operation"), array();
        array out = a.copy();
        out.extend(b);
        return out;
    }
    friend SNAKEHEAD_INLINE array operator*(const array& a, Int n)
    {
        std::int64_t times;
        if (!a.repeats(n, times)) [[unlikely]]
            return array();
        array out = a.copy();
        (void)detail::array_repeat(out.o_, times);
        return out;
    }
    friend SNAKEHEAD_INLINE array operator*(Int n, const array& a) { return a * n; }
    friend SNAKEHEAD_INLINE const array& operator+=(const array& a, const array& b)
    {
        a.extend(b);
        return a;
    }
    friend SNAKEHEAD_INLINE const array& operator*=(const array& a, Int n)
    {
        if (std::int64_t times; a.repeats(n, times)) [[likely]]
            detail::raise_array_fault(detail::array_repeat(a.o_, times));
        return a;
    }

    // By value, whatever the typecodes: the first elements that differ decide, then the lengths (a nan
    // differs from everything, and has no order)
    template <class U>
    inline bool equals(const array<U>& b) const
    {
        return compared(b, false, [](std::int64_t m, std::int64_t n) { return m == n; }, [](const auto&, const auto&) { return false; });
    }
    friend inline bool operator==(const array& a, const array& b) { return a.equals(b); }
    friend inline bool operator!=(const array& a, const array& b) { return !a.equals(b); }
    friend inline bool operator<(const array& a, const array& b)
    {
        return a.compared(b, true, [](std::int64_t m, std::int64_t n) { return m < n; }, [](const T& x, const T& y) { return x < y; });
    }
    friend inline bool operator<=(const array& a, const array& b)
    {
        return a.compared(b, true, [](std::int64_t m, std::int64_t n) { return m <= n; }, [](const T& x, const T& y) { return x <= y; });
    }
    friend inline bool operator>(const array& a, const array& b) { return b < a; }
    friend inline bool operator>=(const array& a, const array& b) { return b <= a; }

    // the bytes, for struct, bytes() and a C API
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
    // what another thread cannot change: a copy of an array that others may reach
    inline array stable() const
    {
        if constexpr (atomic_operations)
            if (detail::shared_for_read(o_)) [[unlikely]]
                return copy();
        return *this;
    }
    // a buffer lent (snakehead.ffi): data() stays valid until unlend(), as the length stays
    inline void lend() const { detail::lend(o_); }
    inline void unlend() const { detail::count_lent(o_, -1); }
    inline std::uint8_t* data() const { return o_->items.begin(); }

    // for x in a: by index, rereading the length each step, as CPython does (the test and the read are
    // one operation)
    class iterator {
    public:
        iterator() = default;
        inline iterator(ArrayObject* o, std::int64_t i) : o_(o), i_(i) {}
        inline T operator*() const { return detail::array_value<T>(o_->code, bits_); }
        inline iterator& operator++()
        {
            ++i_;
            return *this;
        }
        inline bool operator!=(const iterator&)
        {
            const Locked hold(o_);
            if (i_ >= o_->count())
                return false;
            bits_ = detail::array_load_as<T>(o_, i_);
            return true;
        }
        inline void trace_fields(Tracer& t) const { t.edge(o_); }

    private:
        ArrayObject* o_ = nullptr;
        std::int64_t i_ = 0;
        std::uint64_t bits_ = 0;
    };
    inline iterator begin() const { return {o_, 0}; }
    inline iterator end() const { return {o_, 0}; }

    inline void trace_fields(Tracer& t) const { t.edge(o_); }
    inline ArrayObject* object() const { return o_; }

#if !defined(SNAKEHEAD_THREADS)
    // The items as they lie, for the quick copy of a loop (quick_items)
    SNAKEHEAD_INLINE bool quick(double*& items, std::int64_t& n) const
        requires std::is_same_v<T, double>
    {
        if (o_->code != 'd') [[unlikely]]
            return false;
        items = reinterpret_cast<double*>(o_->items.begin());
        n = static_cast<std::int64_t>(o_->items.size() >> 3);
        return true;
    }
    inline const ArrayObject* quick_object() const { return o_; }
#endif

private:
    inline constexpr array(ArrayObject* o, int) : o_(o) {}
    template <class U>
    friend class array;

    // whether there is an element at index i, which becomes its place (the array's lock held)
    SNAKEHEAD_INLINE bool position(std::int64_t& i) const
    {
        const std::int64_t n = o_->count();
        if (i < 0)
            i += n;
        return static_cast<std::uint64_t>(i) < static_cast<std::uint64_t>(n);
    }
    inline std::int64_t find(T value, std::int64_t start, std::int64_t stop) const
    {
        const array a = stable();
        const std::int64_t n = a.o_->count();
        start = start < 0 ? (start + n < 0 ? 0 : start + n) : start;
        stop = stop < 0 ? stop + n : stop < n ? stop : n;
        for (std::int64_t i = start; i < stop; ++i)
            if (a.unchecked(i) == value)
                return i;
        return -1;
    }
    detail::ArrayFault extend_(const list<T>& from) const
    {
        const list<T> xs = from.stable();
        const std::int64_t n = xs.size().value();
        detail::ArrayFault f;
        std::uint8_t chunk[4096];
        const std::int64_t room = static_cast<std::int64_t>(sizeof chunk) >> o_->shift;
        for (std::int64_t done = 0; done < n && f.why == nullptr;) {
            std::int64_t k = 0;
            for (; k < room && done < n; ++k, ++done) {
                const std::uint64_t bits = detail::array_bits(o_->code, xs.unchecked(done), f);
                if (f.why != nullptr) [[unlikely]]
                    break;
                detail::array_save(chunk, o_->shift, k, bits);
            }
            if (k != 0)
                if (const detail::ArrayFault g = detail::array_append_bytes(o_, chunk, static_cast<std::size_t>(k) << o_->shift); g.why != nullptr) [[unlikely]]
                    return g;
        }
        return f;
    }
    // SPEC.md 4.3's memory rule, as a bytearray's *
    SNAKEHEAD_INLINE bool repeats(Int n, std::int64_t& times) const
    {
        if (!detail::count_fits(n, times)) [[unlikely]]
            return false;
        const std::uint64_t count = request_bytes(static_cast<std::size_t>(size().value()) << o_->shift, times > 0 ? static_cast<std::uint64_t>(times) : 0);
        return check_request(count, count);
    }
    template <class U, class ByLength, class ByItems>
    bool compared(const array<U>& other, bool ordered, ByLength lengths, ByItems items) const
    {
        const array a = stable();
        const array<U> b = other.stable();
        const std::int64_t m = a.o_->count(), n = b.o_->count();
        if (!ordered && m != n)
            return false;
        for (std::int64_t i = 0; i < m && i < n; ++i) {
            const T x = a.unchecked(i);
            const U y = b.unchecked(i);
            if (!same_value(x, y))
                return items(x, y);
        }
        return lengths(m, n);
    }
    template <class U>
    static bool same_value(const T& x, const U& y)
    {
        if constexpr (std::is_same_v<T, double> && !std::is_same_v<U, double>)
            return y == x;
        else
            return x == y;
    }

    ArrayObject* o_;
};

template <class T>
SNAKEHEAD_INLINE Int len(const array<T>& a) { return a.size(); }
#if !defined(SNAKEHEAD_THREADS)
// For the quick copy of a loop (compiler/ocaml/src/lower/quick.ml): the items of an array('d') and how many there are, good until
// the next safe point; false for an array('f')
SNAKEHEAD_INLINE bool quick_items(const array<double>& a, double*& items, std::int64_t& n) { return a.quick(items, n); }
// The same of the array at an index of a list; false where the list has none there, or the index counts from its end
SNAKEHEAD_INLINE bool quick_row(const list<array<double>>& rows, std::int64_t i, double*& items, std::int64_t& n)
{
    const std::optional<array<double>> a = rows.at_now(i);
    return a && a->quick(items, n);
}
// An array of ints; false for one of unsigned longs, whose items may be past 63 bits
struct QuickInts {
    const ArrayObject* of = nullptr;
    const std::uint8_t* items = nullptr;
    std::int64_t size = 0;
    char code = 0;
};
SNAKEHEAD_INLINE bool quick_ints(const array<Int>& a, QuickInts& out)
{
    const ArrayObject* const o = a.quick_object();
    if (o->code == 'Q' || o->code == 'L') [[unlikely]]
        return false;
    out = {o, o->items.begin(), o->count(), o->code};
    return true;
}
SNAKEHEAD_INLINE std::int64_t quick_int_item(const QuickInts& a, std::int64_t i)
{
    if (a.code == 'i') [[likely]] {
        std::int32_t v;
        std::memcpy(&v, a.items + i * 4, 4);
        return v;
    }
    return static_cast<std::int64_t>(detail::array_load(a.of, i));
}
#endif
template <class T>
inline str repr(const array<T>& a) { return str(detail::array_text(a.object())); }
template <class T>
inline std::string to_text(const array<T>& a) { return detail::array_text(a.object()); }

// The operations as the compiler calls them (Semantic.Array_check): array_NAME of the array, whose
// raises are told by the prefix; the constructors of a typecode known when compiling.
template <class T, char C>
SNAKEHEAD_INLINE array<T> array_new() { return array<T>::of_code(C); }
template <class T, char C>
SNAKEHEAD_INLINE array<T> array_of_list(const list<T>& xs) { return array<T>::of_list(C, xs); }
template <class T, char C>
SNAKEHEAD_INLINE array<T> array_of_bytes(ByteView b) { return array<T>::of_bytes(C, b); }
template <class T, char C>
SNAKEHEAD_INLINE array<T> array_of_array(const array<T>& a) { return array<T>::of_list(C, a.tolist()); }
#define SNAKEHEAD_ARRAY_OP(NAME) \
    template <class T, class... A> \
    SNAKEHEAD_INLINE auto array_##NAME(const array<T>& a, const A&... x) { return a.NAME(x...); }
SNAKEHEAD_ARRAY_OP(append)
SNAKEHEAD_ARRAY_OP(extend)
SNAKEHEAD_ARRAY_OP(insert)
SNAKEHEAD_ARRAY_OP(pop)
SNAKEHEAD_ARRAY_OP(remove)
SNAKEHEAD_ARRAY_OP(index)
SNAKEHEAD_ARRAY_OP(count)
SNAKEHEAD_ARRAY_OP(contains)
SNAKEHEAD_ARRAY_OP(reverse)
SNAKEHEAD_ARRAY_OP(tolist)
SNAKEHEAD_ARRAY_OP(tobytes)
SNAKEHEAD_ARRAY_OP(frombytes)
SNAKEHEAD_ARRAY_OP(typecode)
SNAKEHEAD_ARRAY_OP(itemsize)
SNAKEHEAD_ARRAY_OP(byteswap)
SNAKEHEAD_ARRAY_OP(clear)
SNAKEHEAD_ARRAY_OP(slice)
SNAKEHEAD_ARRAY_OP(set_slice)
SNAKEHEAD_ARRAY_OP(erase)
SNAKEHEAD_ARRAY_OP(erase_slice)
#undef SNAKEHEAD_ARRAY_OP
template <class T>
SNAKEHEAD_INLINE void array_extend_array(const array<T>& a, const array<T>& b) { a.extend(b); }
SNAKEHEAD_INLINE void array_extend_ints(const array<Int>& a, const list<Int>& xs) { a.extend(xs); }

}  // namespace snakehead
