// SPDX-License-Identifier: MIT AND PSF-2.0
// snakehead::array's parts that are not inline (array.hpp): the object's type, the OverflowError of
// a value its typecode cannot hold, the BufferError of a lent buffer.
//
// The ranges and messages are CPython 3.14's Modules/arraymodule.c. Copyright (c) 2001 Python
// Software Foundation; All Rights Reserved. Used under the PSF License Agreement, with the rest of
// CPython's LICENSE (snakehead/runtime/LICENSE-CPYTHON). Changes: the checks as one function.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <climits>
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

void array_locked() { fault(FaultKind::BufferError, "cannot resize an array that is exporting buffers"); }

}  // namespace detail

}  // namespace snakehead
