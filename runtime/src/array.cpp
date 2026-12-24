// SPDX-License-Identifier: MIT AND PSF-2.0
// snakehead::array's parts that are not inline (array.hpp): the object's type, the OverflowError of
// a value its typecode cannot hold, and the operations on the bytes, alike for every typecode.
//
// The ranges and messages are CPython 3.14's Modules/arraymodule.c. Copyright (c) 2001 Python
// Software Foundation; All Rights Reserved. Used under the PSF License Agreement, with the rest of
// CPython's LICENSE (snakehead/runtime/LICENSE-CPYTHON). Changes: the checks as one function.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <climits>
#include <cstdint>
#include <cstring>
#include <string>
#include <vector>
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/array.hpp"
#endif

namespace snakehead {

const GcType ArrayObject::gc_type = heap_type<ArrayObject>();
const Descriptor ArrayObject::descriptor{"array", nullptr, &ArrayObject::gc_type, "array", type_id("array", "array"),
                                         Kind::Class, 0, object_offset_of<ArrayObject>};

namespace detail {

namespace {

// CPython reads the value into a C type before the typecode's own range: these are that step's
// errors, then the typecode's
const char* signed_error(Int v, long long low, long long high, const char* less, const char* greater)
{
    if (v < Int(static_cast<std::int64_t>(low)))
        return less;
    if (v > Int(static_cast<std::int64_t>(high)))
        return greater;
    return nullptr;
}

bool fits_long(Int v) { return v >= Int(static_cast<std::int64_t>(LONG_MIN)) && v <= Int(static_cast<std::int64_t>(LONG_MAX)); }

}  // namespace

const char* array_range_error(char code, Int value)
{
    constexpr const char* too_long = "Python int too large to convert to C long";
    constexpr const char* too_ulong = "Python int too large to convert to C unsigned long";
    constexpr const char* negative = "can't convert negative value to unsigned int";
    const Int u64_max = Int::from_u64(UINT64_MAX);
    switch (code) {
    case 'b':
        if (!fits_long(value))
            return too_long;
        // (CPython reads it as a short first)
        if (const char* e = signed_error(value, -32768, 32767, "signed short integer is less than minimum", "signed short integer is greater than maximum"))
            return e;
        return signed_error(value, -128, 127, "signed char is less than minimum", "signed char is greater than maximum");
    case 'B':
        return !fits_long(value) ? too_long
                                 : signed_error(value, 0, 255, "unsigned byte integer is less than minimum", "unsigned byte integer is greater than maximum");
    case 'h':
        return !fits_long(value) ? too_long
                                 : signed_error(value, -32768, 32767, "signed short integer is less than minimum", "signed short integer is greater than maximum");
    case 'H':
        if (!fits_long(value))
            return too_long;
        if (const char* e = signed_error(value, INT_MIN, INT_MAX, "signed integer is less than minimum", "signed integer is greater than maximum"))
            return e;
        return signed_error(value, 0, 65535, "unsigned short is less than minimum", "unsigned short is greater than maximum");
    case 'i':
        return !fits_long(value) ? too_long
                                 : signed_error(value, INT_MIN, INT_MAX, "signed integer is less than minimum", "signed integer is greater than maximum");
    case 'I':
    case 'L':
        if (value < Int(0))
            return negative;
        if (value > u64_max || (sizeof(long) == 4 && value > Int(static_cast<std::int64_t>(0xffffffffLL))))
            return too_ulong;
        if (code == 'I' && value > Int(static_cast<std::int64_t>(0xffffffffLL)))
            return "unsigned int is greater than maximum";
        return nullptr;
    case 'l':
        return fits_long(value) ? nullptr : too_long;
    case 'q':
        return value >= Int(INT64_MIN) && value <= Int(INT64_MAX) ? nullptr : "int too big to convert";
    default:   // 'Q'
        if (value < Int(0))
            return "can't convert negative int to unsigned";
        return value > u64_max ? "int too big to convert" : nullptr;
    }
}

ArrayObject* array_make(char code)
{
    ArrayObject* o = make<ArrayObject>();
    o->code = code;
    o->shift = array_shift(code);
    return o;
}

ArrayObject* array_copy(const ArrayObject* o)
{
    ArrayObject* out = array_make(o->code);
    const LockedRead hold(o);
    out->items.assign(o->items.begin(), o->items.end());
    return out;
}

ArrayFault array_append_bytes(ArrayObject* o, const std::uint8_t* p, std::size_t n)
{
    if (n == 0)
        return {};
    const LockedWrite hold(o);
    if (held_fast(o))
        return array_is_lent;
    o->items.insert(o->items.end(), p, p + n);   // (safe when p is this array's)
    return {};
}

ArrayFault array_extend_with(ArrayObject* o, const ArrayObject* from)
{
    if (from->code != o->code)
        return {"can only extend with array of same kind", FaultKind::TypeError};
    const LockedPairWrite hold(o, from);
    if (from->items.empty())
        return {};
    if (held_fast(o))
        return array_is_lent;
    o->items.insert(o->items.end(), from->items.begin(), from->items.end());
    return {};
}

ArrayFault array_insert(ArrayObject* o, std::int64_t at, std::uint64_t bits)
{
    std::uint8_t raw[8];
    array_save(raw, o->shift, 0, bits);
    const LockedWrite hold(o);
    if (held_fast(o))
        return array_is_lent;
    const std::int64_t n = o->count();
    if (at < 0)
        at = at + n < 0 ? 0 : at + n;
    at = at > n ? n : at;
    o->items.insert(o->items.begin() + (at << o->shift), raw, raw + (std::size_t{1} << o->shift));
    return {};
}

namespace {
// the bytes from `at` on, `n` of them, gone (the array's lock held)
void drop_bytes(ArrayObject* o, std::size_t at, std::size_t n)
{
    std::uint8_t* p = o->items.begin();
    std::memmove(p + at, p + at + n, o->items.size() - at - n);
    for (std::size_t k = 0; k < n; ++k)
        o->items.pop_back();
}
void drop_slice(ArrayObject* o, const SliceRange& r)
{
    if (r.count == 0)
        return;
    const std::size_t width = std::size_t{1} << o->shift;
    if (r.step == 1 || r.count == 1)
        return drop_bytes(o, static_cast<std::size_t>(r.start) * width, static_cast<std::size_t>(r.count) * width);
    const std::int64_t first = r.step > 0 ? r.start : r.start + r.step * (r.count - 1);
    const std::int64_t by = r.step > 0 ? r.step : -r.step;
    const std::int64_t n = o->count();
    std::uint8_t* p = o->items.begin();
    std::int64_t kept = first;
    for (std::int64_t i = first; i < n; ++i) {
        if ((i - first) % by == 0 && (i - first) / by < r.count)
            continue;
        std::memmove(p + static_cast<std::size_t>(kept) * width, p + static_cast<std::size_t>(i) * width, width);
        ++kept;
    }
    for (std::size_t k = static_cast<std::size_t>(n - kept) * width; k != 0; --k)
        o->items.pop_back();
}
}  // namespace

ArrayFault array_take(ArrayObject* o, std::int64_t at, std::uint64_t& bits)
{
    const LockedWrite hold(o);
    const std::int64_t n = o->count();
    if (n == 0)
        return {"pop from empty array", FaultKind::IndexError};
    if (at < 0)
        at += n;
    if (at < 0 || at >= n)
        return {"pop index out of range", FaultKind::IndexError};
    if (held_fast(o))
        return array_is_lent;
    bits = array_load(o, at);
    drop_bytes(o, static_cast<std::size_t>(at) << o->shift, std::size_t{1} << o->shift);
    return {};
}

ArrayFault array_erase(ArrayObject* o, std::int64_t at)
{
    const LockedWrite hold(o);
    const std::int64_t n = o->count();
    if (at < 0)
        at += n;
    if (at < 0 || at >= n)
        return {"array assignment index out of range", FaultKind::IndexError};
    if (held_fast(o))
        return array_is_lent;
    drop_bytes(o, static_cast<std::size_t>(at) << o->shift, std::size_t{1} << o->shift);
    return {};
}

ArrayFault array_erase_slice(ArrayObject* o, Bound lo, Bound hi, Int step)
{
    const LockedWrite hold(o);
    if (held_fast(o))   // (of no element too, as CPython's)
        return array_is_lent;
    drop_slice(o, slice_range(lo, hi, step, o->count()));
    return {};
}

ArrayObject* array_slice(const ArrayObject* o, Bound lo, Bound hi, Int step)
{
    ArrayObject* out = array_make(o->code);
    const LockedRead hold(o);
    const SliceRange r = slice_range(lo, hi, step, o->count());
    const std::size_t width = std::size_t{1} << o->shift;
    const std::uint8_t* p = o->items.begin();
    if (r.count == 0)
        return out;
    if (r.step == 1) {
        const std::uint8_t* from = p + static_cast<std::size_t>(r.start) * width;
        out->items.assign(from, from + static_cast<std::size_t>(r.count) * width);
        return out;
    }
    out->items.reserve(static_cast<std::size_t>(r.count) * width);
    for (std::int64_t k = 0, i = r.start; k < r.count; ++k, i += r.step) {
        const std::uint8_t* from = p + static_cast<std::size_t>(i) * width;
        out->items.insert(out->items.end(), from, from + width);
    }
    return out;
}

ArrayFault array_set_slice(ArrayObject* o, Bound lo, Bound hi, Int step, const ArrayObject* values, std::int64_t& given, std::int64_t& wanted)
{
    if (values->code != o->code)
        return {"bad argument type for built-in operation", FaultKind::TypeError};
    const LockedPairWrite hold(o, values);
    // a copy first: the values may be this array's
    const std::vector<std::uint8_t> v(values->items.begin(), values->items.end());
    const std::size_t width = std::size_t{1} << o->shift;
    const SliceRange r = slice_range(lo, hi, step, o->count());
    given = static_cast<std::int64_t>(v.size() / width);
    wanted = r.count;
    if ((given == 0 || given != r.count) && held_fast(o))
        return array_is_lent;
    if (r.step == 1) {
        const std::size_t at = static_cast<std::size_t>(r.start) * width, old = static_cast<std::size_t>(r.count) * width;
        const std::size_t same = old < v.size() ? old : v.size();
        if (same != 0)
            std::memcpy(o->items.begin() + at, v.data(), same);
        if (old > same)
            drop_bytes(o, at + same, old - same);
        else if (v.size() > same)
            o->items.insert(o->items.begin() + at + same, v.data() + same, v.data() + v.size());
        return {};
    }
    if (given == 0) {
        drop_slice(o, r);
        return {};
    }
    if (given != r.count)
        return {"", FaultKind::ValueError};
    for (std::int64_t k = 0, i = r.start; k < r.count; ++k, i += r.step)
        std::memcpy(o->items.begin() + static_cast<std::size_t>(i) * width, v.data() + static_cast<std::size_t>(k) * width, width);
    return {};
}

ArrayFault array_clear(ArrayObject* o)
{
    const LockedWrite hold(o);
    if (o->items.empty())
        return {};
    if (held_fast(o))
        return array_is_lent;
    o->items.clear();
    return {};
}

ArrayFault array_repeat(ArrayObject* o, std::int64_t times)
{
    const LockedWrite hold(o);
    if (o->items.empty() || times == 1)
        return {};
    if (held_fast(o))
        return array_is_lent;
    if (times <= 0) {
        o->items.clear();
        return {};
    }
    const std::vector<std::uint8_t> one(o->items.begin(), o->items.end());
    o->items.reserve(one.size() * static_cast<std::size_t>(times));
    for (std::int64_t k = 1; k < times; ++k)
        o->items.insert(o->items.end(), one.data(), one.data() + one.size());
    return {};
}

void array_reverse(ArrayObject* o)
{
    const LockedWrite hold(o);
    std::uint8_t* p = o->items.begin();
    const std::size_t width = std::size_t{1} << o->shift;
    for (std::int64_t i = 0, j = o->count() - 1; i < j; ++i, --j) {
        std::uint8_t held[8];
        std::memcpy(held, p + static_cast<std::size_t>(i) * width, width);
        std::memcpy(p + static_cast<std::size_t>(i) * width, p + static_cast<std::size_t>(j) * width, width);
        std::memcpy(p + static_cast<std::size_t>(j) * width, held, width);
    }
}

void array_byteswap(ArrayObject* o)
{
    const LockedWrite hold(o);
    const std::size_t width = std::size_t{1} << o->shift;
    for (std::uint8_t* p = o->items.begin(); p != o->items.end(); p += width)
        for (std::size_t i = 0, j = width - 1; i < j; ++i, --j) {
            const std::uint8_t b = p[i];
            p[i] = p[j];
            p[j] = b;
        }
}

// array('I', [1, 2]), as CPython writes it
std::string array_text(const ArrayObject* shared)
{
    const ArrayObject* o = atomic_operations && shared_now(shared) ? array_copy(shared) : shared;
    std::string out = std::string("array('") + o->code + "'";
    const std::int64_t n = o->count();
    for (std::int64_t i = 0; i < n; ++i) {
        out += i == 0 ? ", [" : ", ";
        const std::uint64_t bits = array_load(o, i);
        if (o->code == 'f' || o->code == 'd')
            out += to_text(array_value<double>(o->code, bits));
        else if (o->code == 'Q' || o->code == 'L')
            out += std::to_string(bits);
        else
            out += std::to_string(static_cast<std::int64_t>(bits));
    }
    return out + (n == 0 ? ")" : "])");
}

std::string array_slice_message(std::int64_t given, std::int64_t wanted)
{
    return "attempt to assign array of size " + std::to_string(given) + " to extended slice of size " + std::to_string(wanted);
}

}  // namespace detail

}  // namespace snakehead
