// SPDX-License-Identifier: MIT
// The runtime's core, messages in an array of a fixed size (snakehead/core/message.hpp).
#include "snakehead/core/message.hpp"

#include "snakehead/core/number.hpp"
#include "snakehead/core/text.hpp"
#include "snakehead/low.hpp"

namespace snakehead::core::message {

namespace low = snakehead::low;

extern "C" {

size_t snk_message_cut(const char* t, size_t n)
{
    size_t at = n;
    while (at > 0 && n - at < snk_utf8_max - 1 && snk_utf8_is_continuation(low::load<char>(t, at)))
        --at;
    return snk_utf8_is_continuation(low::load<char>(t, at)) ? n : at;
}

snk_message snk_message_on(char* out, size_t room)
{
    snk_message r;
    r.out = out;
    r.room = room;
    r.size = 0;
    r.full = room == 0;
    if (room > 0)
        low::store<char>(out, 0, 0);
    return r;
}

void snk_message_text(snk_message* to, const char* t, size_t n)
{
    if (to->full || n == 0)
        return;
    size_t fits = to->room - to->size - 1;
    if (n <= fits) {
        fits = n;
    } else {
        to->full = true;
        fits = snk_message_cut(t, fits);
    }
    low::copy(low::at(to->out, to->size), t, fits);
    to->size += fits;
    low::store<char>(to->out, to->size, 0);
}

void snk_message_unsigned(snk_message* to, uint64_t v)
{
    char digits[snk_int_text_max];
    snk_message_text(to, digits, snk_u64_text(digits, v));
}

void snk_message_signed(snk_message* to, int64_t v)
{
    char digits[snk_int_text_max];
    snk_message_text(to, digits, snk_i64_text(digits, v));
}

void snk_message_hex(snk_message* to, uint64_t v, int digits)
{
    char text[16];
    int at = 16;
    uint64_t left = v;
    while (at > 0 && (left != 0 || at > 16 - digits || at == 16)) {
        --at;
        const int d = static_cast<int>(left & 15);
        text[at] = static_cast<char>(d < 10 ? '0' + d : 'a' + d - 10);
        left >>= 4;
    }
    snk_message_text(to, low::at(text, static_cast<size_t>(at)), static_cast<size_t>(16 - at));
}

}  // extern "C"

}  // namespace snakehead::core::message
