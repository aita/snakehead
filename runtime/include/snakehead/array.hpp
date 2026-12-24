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
#include <cstdint>
#include <cstring>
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
    std::uint32_t exports = 0;   // buffers lent out: no change of length while there is one
    char code = 'b';
    std::uint8_t shift = 0;      // an element is 1 << shift bytes
    inline void trace_fields(Tracer& t) const { items.trace_buffer(t); }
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
// CPython's OverflowError for an int the typecode cannot hold, or null
const char* array_range_error(char code, Int value);
[[noreturn]] SNAKEHEAD_COLD void array_locked();
// the two's complement bits of an int of -2**63 to 2**64 - 1
SNAKEHEAD_INLINE std::uint64_t int_bits_u64(Int value)
{
    if (value < Int(0) || value <= INT64_MAX)
        return static_cast<std::uint64_t>(value.value());
    return static_cast<std::uint64_t>((value - Int::wrapped(INT64_MAX) - Int(1)).value()) + (std::uint64_t{1} << 63);
}
}  // namespace detail

template <class T>
class array {
    static_assert(std::is_same_v<T, Int> || std::is_same_v<T, double>);

public:
    inline array() : o_(nullptr) {}
    // array(code): empty (the compiler has checked the typecode against T)
    static inline array of_code(char code)
    {
        array a(make<ArrayObject>(), 0);
        a.o_->code = code;
        a.o_->shift = detail::array_shift(code);
        return a;
    }
    static inline array of_object(ArrayObject* o) { return array(o, 0); }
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

    SNAKEHEAD_INLINE std::size_t count_() const { return o_->items.size() >> o_->shift; }
    inline Int size() const { return Int::of_size(count_()); }
    inline Int itemsize() const { return Int(std::int64_t{1} << o_->shift); }
    inline str typecode() const { return str(std::string_view(&o_->code, 1)); }

    // the element at a position already checked: one switch over the typecode
    SNAKEHEAD_INLINE T unchecked(std::int64_t i) const
    {
        const std::uint8_t* p = o_->items.begin();
        if constexpr (std::is_same_v<T, double>) {
            if (o_->code == 'f')
                return static_cast<double>(load<float>(p, i));
            return load<double>(p, i);
        } else {
            switch (o_->code) {
            case 'b': return Int(static_cast<std::int64_t>(load<std::int8_t>(p, i)));
            case 'B': return Int(static_cast<std::int64_t>(load<std::uint8_t>(p, i)));
            case 'h': return Int(static_cast<std::int64_t>(load<std::int16_t>(p, i)));
            case 'H': return Int(static_cast<std::int64_t>(load<std::uint16_t>(p, i)));
            case 'i': return Int(static_cast<std::int64_t>(load<std::int32_t>(p, i)));
            case 'I': return Int::fit(static_cast<std::int64_t>(load<std::uint32_t>(p, i)));
            case 'l': return Int::fit(static_cast<std::int64_t>(load<long>(p, i)));
            case 'L': return Int::from_u64(static_cast<std::uint64_t>(load<unsigned long>(p, i)));
            case 'q': return Int::fit(load<std::int64_t>(p, i));
            default: return Int::from_u64(load<std::uint64_t>(p, i));
            }
        }
    }
    SNAKEHEAD_INLINE T operator[](Int index) const { return unchecked(position(index.index(), "array index out of range")); }
    SNAKEHEAD_INLINE void set(Int index, T value) const { store(position(index.index(), "array assignment index out of range"), value); }

    SNAKEHEAD_INLINE void append(T value) const
    {
        resizable();
        check(value);
        grow(1);
        store(static_cast<std::int64_t>(count_()) - 1, value);
    }
    // a list's items (array(code, xs) too): converted a chunk at a time, each copied in one go
    inline void extend(const list<T>& xs) const
    {
        const std::int64_t n = xs.size().value();
        if (n == 0)
            return;
        resizable();
        o_->items.reserve(o_->items.size() + (static_cast<std::size_t>(n) << o_->shift));
        const char* error = nullptr;
        std::uint8_t chunk[4096];
        const std::int64_t room = static_cast<std::int64_t>(sizeof chunk) >> o_->shift;
        for (std::int64_t done = 0; done < n && error == nullptr;) {
            std::int64_t k = 0;
            for (; k < room && done < n; ++k, ++done) {
                const T value = xs.unchecked(done);
                if constexpr (std::is_same_v<T, Int>) {
                    // (CPython appends one by one: what comes before a value that does not fit stays)
                    error = detail::array_range_error(o_->code, value);
                    if (error != nullptr)
                        break;
                }
                put(chunk, k, value);
            }
            o_->items.insert(o_->items.end(), chunk, chunk + (k << o_->shift));
        }
        if (error != nullptr)
            fault(FaultKind::OverflowError, error);
    }
    // extend(a) of another array: of the same typecode (a's own too)
    SNAKEHEAD_INLINE void extend(const array& a) const
    {
        if (a.o_->code != o_->code)
            fault(FaultKind::TypeError, "can only extend with array of same kind");
        append_raw(a.o_->items.begin(), a.o_->items.size());
    }
    SNAKEHEAD_INLINE void frombytes(ByteView b) const
    {
        if (b.size % (std::size_t{1} << o_->shift) != 0)
            fault(FaultKind::ValueError, "bytes length not a multiple of item size");
        append_raw(b.data, b.size);
    }
    inline bytes tobytes() const { return bytes(view()); }
    inline list<T> tolist() const
    {
        list<T> out;
        const auto n = static_cast<std::int64_t>(count_());
        for (std::int64_t i = 0; i < n; ++i)
            out.append(unchecked(i));
        return out;
    }

    SNAKEHEAD_INLINE T pop() const
    {
        if (count_() == 0)
            fault(FaultKind::IndexError, "pop from empty array");
        return pop(Int(-1));
    }
    SNAKEHEAD_INLINE T pop(Int index) const
    {
        if (count_() == 0)
            fault(FaultKind::IndexError, "pop from empty array");
        const std::int64_t i = position(index.index(), "pop index out of range");
        resizable();
        const T value = unchecked(i);
        remove_at(i);
        return value;
    }
    SNAKEHEAD_INLINE void insert(Int index, T value) const
    {
        resizable();
        check(value);
        const auto n = static_cast<std::int64_t>(count_());
        std::int64_t i = index.index();
        if (i < 0)
            i += n;
        i = i < 0 ? 0 : i > n ? n : i;
        grow(1);
        std::uint8_t* p = o_->items.begin();
        std::memmove(p + ((i + 1) << o_->shift), p + (i << o_->shift), static_cast<std::size_t>(n - i) << o_->shift);
        store(i, value);
    }
    SNAKEHEAD_INLINE void remove(T value) const { remove_at(found(value, "array.remove(x): x not in array", true)); }
    SNAKEHEAD_INLINE Int index(T value) const { return Int(found(value, "array.index(x): x not in array", false)); }
    inline Int count(T value) const
    {
        std::int64_t c = 0;
        const auto n = static_cast<std::int64_t>(count_());
        for (std::int64_t i = 0; i < n; ++i)
            c += unchecked(i) == value ? 1 : 0;
        return c;
    }
    inline bool contains(T value) const { return count(value) != Int(0); }
    inline void reverse() const
    {
        std::uint8_t* p = o_->items.begin();
        const std::size_t width = std::size_t{1} << o_->shift;
        for (std::size_t i = 0, j = count_(); i + 1 < j; ++i, --j) {
            std::uint8_t held[8];
            std::memcpy(held, p + i * width, width);
            std::memcpy(p + i * width, p + (j - 1) * width, width);
            std::memcpy(p + (j - 1) * width, held, width);
        }
    }
    inline array copy() const
    {
        array a = of_code(o_->code);
        a.o_->items.assign(o_->items.begin(), o_->items.end());
        return a;
    }

    // == by value, whatever the typecodes (array('I', [1]) == array('d', [1.0]))
    template <class U>
    inline bool equals(const array<U>& b) const
    {
        if (count_() != b.count_())
            return false;
        const auto n = static_cast<std::int64_t>(count_());
        for (std::int64_t i = 0; i < n; ++i) {
            if constexpr (std::is_same_v<T, U>) {
                if (!(unchecked(i) == b.unchecked(i)))
                    return false;
            } else if constexpr (std::is_same_v<T, double>) {
                if (!(b.unchecked(i) == unchecked(i)))
                    return false;
            } else {
                if (!(unchecked(i) == b.unchecked(i)))
                    return false;
            }
        }
        return true;
    }

    // the bytes, for struct, bytes() and a C API
    inline std::string_view view() const
    {
        return o_->items.empty() ? std::string_view() : std::string_view(reinterpret_cast<const char*>(o_->items.begin()), o_->items.size());
    }
    inline operator ByteView() const { return ByteView{o_->items.begin(), o_->items.size()}; }
    // a buffer lent (snakehead.ffi): data() stays valid until unlend(), as the length stays
    inline void lend() const { ++o_->exports; }
    inline void unlend() const { --o_->exports; }
    inline std::uint8_t* data() const { return o_->items.begin(); }

    // for x in a: by index, rereading the length each step, as CPython does
    class iterator {
    public:
        iterator() = default;
        inline iterator(ArrayObject* o, std::size_t i) : o_(o), i_(i) {}
        inline T operator*() const { return array::of_object(o_).unchecked(static_cast<std::int64_t>(i_)); }
        inline iterator& operator++()
        {
            ++i_;
            return *this;
        }
        inline bool operator!=(const iterator&) const { return i_ < (o_->items.size() >> o_->shift); }
        inline void trace_fields(Tracer& t) const { t.edge(o_); }

    private:
        ArrayObject* o_ = nullptr;
        std::size_t i_ = 0;
    };
    inline iterator begin() const { return {o_, 0}; }
    inline iterator end() const { return {o_, 0}; }

    inline void trace_fields(Tracer& t) const { t.edge(o_); }
    inline ArrayObject* object() const { return o_; }

private:
    inline array(ArrayObject* o, int) : o_(o) {}

    template <class U>
    static SNAKEHEAD_INLINE U load(const std::uint8_t* p, std::int64_t i)
    {
        U v;
        std::memcpy(&v, p + i * static_cast<std::int64_t>(sizeof(U)), sizeof(U));
        return v;
    }
    template <class U>
    static SNAKEHEAD_INLINE void save(std::uint8_t* p, std::int64_t i, U v)
    {
        std::memcpy(p + i * static_cast<std::int64_t>(sizeof(U)), &v, sizeof(U));
    }

    SNAKEHEAD_INLINE void resizable() const
    {
        if (o_->exports != 0) [[unlikely]]
            detail::array_locked();
    }
    SNAKEHEAD_INLINE void check(T value) const
    {
        if constexpr (std::is_same_v<T, Int>) {
            if (const char* message = detail::array_range_error(o_->code, value)) [[unlikely]]
                fault(FaultKind::OverflowError, message);
        }
    }
    // the element at a position already checked (value checked here)
    SNAKEHEAD_INLINE void store(std::int64_t i, T value) const
    {
        check(value);
        put(o_->items.begin(), i, value);
    }
    // element i of the block at p, a value that fits
    SNAKEHEAD_INLINE void put(std::uint8_t* p, std::int64_t i, T value) const
    {
        if constexpr (std::is_same_v<T, double>) {
            if (o_->code == 'f')
                save(p, i, static_cast<float>(value));
            else
                save(p, i, value);
        } else {
            switch (o_->code) {
            case 'b': case 'B': save(p, i, static_cast<std::uint8_t>(value.value())); break;
            case 'h': case 'H': save(p, i, static_cast<std::uint16_t>(value.value())); break;
            case 'i': case 'I': save(p, i, static_cast<std::uint32_t>(value.value())); break;
            case 'l': case 'q': save(p, i, value.value()); break;
            default: save(p, i, detail::int_bits_u64(value)); break;
            }
        }
    }
    SNAKEHEAD_INLINE std::int64_t position(std::int64_t i, const char* message) const
    {
        const auto n = static_cast<std::int64_t>(count_());
        if (i < 0)
            i += n;
        if (static_cast<std::uint64_t>(i) >= static_cast<std::uint64_t>(n)) [[unlikely]]
            fault(FaultKind::IndexError, message);
        return i;
    }
    // room for `by` more elements, zero
    inline void grow(std::size_t by) const
    {
        static constexpr std::uint8_t zeros[8] = {};
        for (std::size_t k = 0; k < by; ++k)
            o_->items.insert(o_->items.end(), zeros, zeros + (std::size_t{1} << o_->shift));
    }
    inline void append_raw(const std::uint8_t* p, std::size_t n) const
    {
        if (n == 0)
            return;
        if (o_->exports != 0) [[unlikely]]
            detail::array_locked();
        o_->items.insert(o_->items.end(), p, p + n);   // (safe when p is this array's)
    }
    inline void remove_at(std::int64_t i) const
    {
        resizable();
        const std::size_t width = std::size_t{1} << o_->shift;
        const std::size_t at = static_cast<std::size_t>(i) * width;
        std::uint8_t* p = o_->items.begin();
        std::memmove(p + at, p + at + width, o_->items.size() - at - width);
        for (std::size_t k = 0; k < width; ++k)
            o_->items.pop_back();
    }
    inline std::int64_t found(T value, const char* message, bool resizing) const
    {
        if (resizing)
            resizable();
        const auto n = static_cast<std::int64_t>(count_());
        for (std::int64_t i = 0; i < n; ++i)
            if (unchecked(i) == value)
                return i;
        fault(FaultKind::ValueError, message);
    }

    ArrayObject* o_;
};

}  // namespace snakehead
