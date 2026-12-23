// SPDX-License-Identifier: MIT
// snakehead.ffi (tier 1 step 1): what generated code needs to call a C
// function of a module that cffi generates (a build file's cdef and set_source; COMPILER.md,
// "snakehead.ffi").
//
// On desktop, with set_source's libraries=, the generated module opens each library and looks
// each function up once, when the program starts (a variable's initializer), and calls it
// through the pointer in a small wrapper of its own; otherwise the C translation unit of the
// module links it. The loader is in runtime/src/ffi.cpp, the one translation unit of the runtime
// that sees <windows.h> or <dlfcn.h>: generated code never does.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <cstddef>
#include <cstdint>
#include <limits>
#include <type_traits>
#endif

#include "core.hpp"

SNAKEHEAD_EXPORT namespace snakehead::ffi {

// The library [name] for snakehead.build's ffi_library(key, ...): with [beside] a file the build
// copied next to the executable, opened by its absolute path there (the library is a build input);
// otherwise a name the system's loader finds (ucrtbase.dll, libm.so.6). A library that does
// not load stops the program with a fatal error that names the key and the path: this runs
// before main, where no fault can be raised (on CPython the extension module does not import).
void* open(const char* name, const char* key, bool beside);

// The address of the symbol [name] in [library], or null when it has none (a weak symbol: the
// call raises AttributeError, missing() below).
void* symbol(void* library, const char* name);

// A call of a function no library of the generated module [mod] has: an AttributeError,
// reported as a host function reports a fault (snakehead_host_fault), so that the caller raises
// it at the line of the call (a weak symbol; with cffi on CPython the extension does not build).
void missing(const char* mod, const char* name);

// A result past what an int holds (an unsigned 64-bit result above 2**63 - 1, with big integers
// off): an OverflowError, reported the same way.
void result_overflow();

// An int argument that does not fit its C type: cffi's OverflowError, reported the same way.
void overflow(std::int64_t v, int bits, bool is_unsigned);
void negative_unsigned();
// one past 64 bits (big integers): CPython's OverflowError of the conversion
void too_big();

// The first of two symbols that is there (a function looked up in set_source's libraries, in
// order).
SNAKEHEAD_INLINE void* either(void* a, void* b)
{
    return a != nullptr ? a : b;
}

// Whether a Python int fits the C integer type T, as cffi checks an argument; an OverflowError
// with cffi's message when it does not ("integer 300 does not fit '8-bit unsigned int'").
template <class T>
    requires std::is_integral_v<T>
SNAKEHEAD_INLINE bool fits(Int v)
{
#if SNAKEHEAD_BIGINT
    if (!v.is_small()) [[unlikely]] {
        // past the small range (no Int is made here: the host call may not allocate): the
        // value when it fits 64 bits, else no C integer type holds it
        std::int64_t w = 0;
        std::uint64_t u = 0;
        if (v.sign() < 0 && std::is_unsigned_v<T>) {
            negative_unsigned();
            return false;
        }
        if (!bigint::to_i64(v.word(), w)) {
            if (std::is_unsigned_v<T> && sizeof(T) == 8 && bigint::to_u64(v.word(), u))
                return true;
            too_big();
            return false;
        }
    }
#endif
    const std::int64_t x = v.value();
    constexpr int bits = static_cast<int>(sizeof(T) * 8);
    if constexpr (std::is_unsigned_v<T>) {
        if (x < 0) [[unlikely]] {
            negative_unsigned();
            return false;
        }
        if constexpr (bits < 64) {
            if (static_cast<std::uint64_t>(x) > static_cast<std::uint64_t>((std::numeric_limits<T>::max)())) [[unlikely]] {
                overflow(x, bits, true);
                return false;
            }
        }
    }
    else if constexpr (bits < 64) {
        if (x < static_cast<std::int64_t>((std::numeric_limits<T>::min)()) || x > static_cast<std::int64_t>((std::numeric_limits<T>::max)())) [[unlikely]] {
            overflow(x, bits, false);
            return false;
        }
    }
    return true;
}

// A C result as the Python value cffi gives: an int (as a host function returns one, a
// std::int64_t), a float, a bool.
template <class T>
SNAKEHEAD_INLINE auto result(T r)
{
    if constexpr (std::is_same_v<T, bool>)
        return r;
    else if constexpr (std::is_floating_point_v<T>)
        return static_cast<double>(r);
    else if constexpr (std::is_unsigned_v<T> && sizeof(T) >= sizeof(std::int64_t)) {
#if SNAKEHEAD_BIGINT
        return static_cast<std::uint64_t>(r);   // made into an int after the host call (int_result)
#else
        if (r > static_cast<T>(INT64_MAX)) [[unlikely]] {
            result_overflow();
            return std::int64_t(0);
        }
        return static_cast<std::int64_t>(r);
#endif
    }
    else
        return static_cast<std::int64_t>(r);
}

// What a wrapper returns for a C result of type T.
template <class T>
using result_t = decltype(result(std::declval<T>()));

#if SNAKEHEAD_BIGINT
// A wrapper's int result as an int, after the host call (which may not allocate): an unsigned
// 64-bit one above 2**63 - 1 is that integer (docs/design/integers.md section 6).
SNAKEHEAD_INLINE Int int_result(std::int64_t r) { return Int(r); }
SNAKEHEAD_INLINE Int int_result(std::uint64_t r) { return Int::from_u64(r); }
#endif

}  // namespace snakehead::ffi
