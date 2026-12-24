// SPDX-License-Identifier: MIT
// The runtime's core: a text put together in an array of a fixed size, for messages (docs/design/c-core.md).
//
// Nothing is allocated and nothing locked, so a fatal error's path may use it. What does not fit is left out, and
// all that comes after it; a character is never cut in two.
#pragma once

#include "snakehead/core/base.hpp"

extern "C" {

// The array, its size, and how much of it is written: a NUL always follows (but in an array of no bytes).
struct snk_message {
    char* out;
    size_t room;
    size_t size;
    bool full;
};
// Where a text cut to its first n bytes ends, n less than its size: n, or before the character the cut would halve.
// (Bytes that are no UTF-8, as of a path in an old encoding, are cut at n.)
SNK_OUT size_t snk_message_cut(const char* t, size_t n);
SNK_OUT snk_message snk_message_on(char* out, size_t room);
SNK_OUT void snk_message_text(snk_message* to, const char* t, size_t n);   // UTF-8
SNK_OUT void snk_message_unsigned(snk_message* to, uint64_t v);
SNK_OUT void snk_message_signed(snk_message* to, int64_t v);
// v in hexadecimal, with zeros in front to so many digits (16 at most)
SNK_OUT void snk_message_hex(snk_message* to, uint64_t v, int digits);

}  // extern "C"
