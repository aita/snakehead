// SPDX-License-Identifier: MIT
// Host calls from the register VM (docs/design/microcontroller.md, 9.13): `snakehead vm` writes,
// beside a program's image, the C++ glue of the host functions it calls (<image>.host.cpp), and
// shvm is built with it and the hosts' sources. The glue's natives take the VM's words and give
// one back, converting them to and from the types generated code passes the host, and call the
// host as generated code does (snakehead::host_call): the same conversions at the boundary, the
// same faults.
//
// Included by the glue after the runtime (its headers, or `import snakehead;`): this header
// names only the runtime's public types, and the words' encoding, which vm.cpp defines too.
#pragma once

#include <bit>
#include <concepts>
#include <cstdint>
#include <type_traits>

namespace snakehead::vm::host {

// A native of the glue: its arguments' words, their count, where its result's word goes.
using Native = void (*)(std::uint64_t* a, std::uint32_t n, std::uint64_t* r);

struct Entry {
    const char* name;   // "host:" and the host function's C++ name, as the image names it
    Native fn;
};

// The VM's words (vm.cpp's Word): an int, a bool or a fixed-width integer as its snakehead::Int's
// word (with big integers, twice a small value or a Big's address + 1; else the value itself), a
// float or an f32 as a double's bits, a reference (a str, a host object, None) as its address.
template <class T>
T from_word(std::uint64_t w);

#ifndef SNAKEHEAD_BIGINT   // (int.hpp's default, which a module does not carry)
#define SNAKEHEAD_BIGINT 1
#endif

inline snakehead::Int int_of_word(std::uint64_t w)
{
#if SNAKEHEAD_BIGINT
    return snakehead::Int::of_word(static_cast<std::int64_t>(w));
#else
    return snakehead::Int(static_cast<std::int64_t>(w));
#endif
}

inline std::uint64_t word_of_int(snakehead::Int v)
{
#if SNAKEHEAD_BIGINT
    return static_cast<std::uint64_t>(v.word());
#else
    return static_cast<std::uint64_t>(v.value());
#endif
}

template <>
inline snakehead::Int from_word<snakehead::Int>(std::uint64_t w) { return int_of_word(w); }
template <>
inline double from_word<double>(std::uint64_t w) { return std::bit_cast<double>(w); }
template <>
inline float from_word<float>(std::uint64_t w) { return static_cast<float>(std::bit_cast<double>(w)); }
template <>
inline bool from_word<bool>(std::uint64_t w) { return int_of_word(w) != snakehead::Int(std::int64_t{0}); }
template <>
inline snakehead::str from_word<snakehead::str>(std::uint64_t w)
{
    return snakehead::str::of_object(reinterpret_cast<snakehead::StrObject*>(static_cast<std::uintptr_t>(w)));
}

// a fixed-width integer: the int's value, which the VM keeps within the type's range
template <class T>
    requires(std::is_integral_v<T> && !std::is_same_v<T, bool>)
T fixed_from_word(std::uint64_t w)
{
    return static_cast<T>(int_of_word(w).low_bits());
}

// a host object (or None: null)
template <class T>
    requires std::is_pointer_v<T>
T pointer_from_word(std::uint64_t w)
{
    return reinterpret_cast<T>(static_cast<std::uintptr_t>(w));
}

inline std::uint64_t to_word(snakehead::Int v) { return word_of_int(v); }
inline std::uint64_t to_word(bool b) { return word_of_int(snakehead::Int(std::int64_t{b ? 1 : 0})); }
inline std::uint64_t to_word(double d) { return std::bit_cast<std::uint64_t>(d); }
inline std::uint64_t to_word(float f) { return std::bit_cast<std::uint64_t>(static_cast<double>(f)); }
inline std::uint64_t to_word(const snakehead::str& s)
{
    return static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(s.object()));
}
template <class T>
    requires(std::is_integral_v<T> && !std::is_same_v<T, bool>)
std::uint64_t to_word(T v)
{
    if constexpr (std::is_same_v<T, std::uint64_t>)
        return word_of_int(snakehead::Int::from_u64(v));
    else
        return word_of_int(snakehead::Int(static_cast<std::int64_t>(v)));
}
template <class T>
std::uint64_t to_word(T* p)
{
    return static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(p));
}

}  // namespace snakehead::vm::host
