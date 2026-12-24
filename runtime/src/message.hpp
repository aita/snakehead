// SPDX-License-Identifier: MIT
// A message of the runtime put together in an array (the runtime's own, not installed): over
// snakehead/core/message.hpp.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <cstddef>
#include <cstdint>
#include <string_view>
#include <type_traits>

#include "snakehead/core/message.hpp"
#endif

namespace snakehead::detail {

// v in hexadecimal, with zeros in front to so many digits
struct Hex {
    std::uint64_t value;
    int digits = 1;
};

inline void put(snk_message& to, std::string_view t) { snk_message_text(&to, t.data(), t.size()); }
inline void put(snk_message& to, const char* t) { put(to, t != nullptr ? std::string_view(t) : std::string_view("(null)")); }
inline void put(snk_message& to, char c) { snk_message_text(&to, &c, 1); }
// t, or its first characters where it has more than `most` bytes
struct Start {
    std::string_view text;
    std::size_t most;
};
inline void put(snk_message& to, Start s)
{
    put(to, s.text.size() <= s.most ? s.text : s.text.substr(0, snk_message_cut(s.text.data(), s.most)));
}
inline void put(snk_message& to, Hex h) { snk_message_hex(&to, h.value, h.digits); }
template <class T>
inline constexpr bool is_message_number = std::is_integral_v<T> && !std::is_same_v<T, bool> && !std::is_same_v<T, char>;
template <class T>
    requires(is_message_number<T>)
void put(snk_message& to, T v)
{
    if constexpr (std::is_signed_v<T>)
        snk_message_signed(&to, v);
    else
        snk_message_unsigned(&to, v);
}
// anything else (a bool, a double, an enumeration) would be converted to a char and written as one byte
template <class T>
    requires(!is_message_number<T> && !std::is_convertible_v<const T&, std::string_view>)
void put(snk_message& to, const T& v) = delete;

// The parts, one after another, into the array: how many bytes, as many as fit; a NUL follows.
template <class... Parts>
std::size_t message_into(char* out, std::size_t room, const Parts&... parts)
{
    snk_message line = snk_message_on(out, room);
    (put(line, parts), ...);
    return line.size;
}
template <std::size_t N, class... Parts>
std::size_t message(char (&out)[N], const Parts&... parts) { return message_into(out, N, parts...); }

}  // namespace snakehead::detail
