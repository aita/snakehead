// SPDX-License-Identifier: MIT
// A message of the runtime put together in an array (the runtime's own, not installed): over
// snakehead/core/message.hpp, whose header the units include before it.
#pragma once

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
    std::size_t n = s.text.size() < s.most ? s.text.size() : s.most;
    while (n > 0 && n < s.text.size() && (static_cast<unsigned char>(s.text[n]) & 0xC0) == 0x80)
        --n;
    put(to, s.text.substr(0, n));
}
inline void put(snk_message& to, Hex h) { snk_message_hex(&to, h.value, h.digits); }
template <class T>
    requires(std::is_integral_v<T> && !std::is_same_v<T, bool> && !std::is_same_v<T, char>)
void put(snk_message& to, T v)
{
    if constexpr (std::is_signed_v<T>)
        snk_message_signed(&to, v);
    else
        snk_message_unsigned(&to, v);
}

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
