// SPDX-License-Identifier: MIT AND PSF-2.0
// The runtime's core, hash() of floats, bytes and texts (snakehead/core/hash.hpp).
//
// Adapted from CPython 3.14's Python/pyhash.c (_Py_HashDouble, siphash13): Copyright (c) 2001 Python Software
// Foundation; All Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's
// LICENSE (snakehead/runtime/LICENSE-CPYTHON). Changes: a float by its bits, without a loop; a key of
// zeros; the bytes taken in words, and a text's code points put into words as they are read.
//
// SipHash-1-3 (Python/pyhash.c), little-endian. CPython's siphash13 is based on csiphash,
// whose notice, as CPython keeps it, is:
/*
 <MIT License>
 Copyright (c) 2013  Marek Majkowski <marek@popcount.org>

 Permission is hereby granted, free of charge, to any person obtaining a copy
 of this software and associated documentation files (the "Software"), to deal
 in the Software without restriction, including without limitation the rights
 to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 copies of the Software, and to permit persons to whom the Software is
 furnished to do so, subject to the following conditions:

 The above copyright notice and this permission notice shall be included in
 all copies or substantial portions of the Software.

 THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
 THE SOFTWARE.
 </MIT License>

 Original location:
    https://github.com/majek/csiphash/
*/
#include "snakehead/core/hash.hpp"

#include "snakehead/core/text.hpp"
#include "snakehead/low.hpp"

namespace snakehead::core::hash {

namespace low = snakehead::low;

// The state of a hash under way
struct sip {
    uint64_t v0, v1, v2, v3;
};

SNK_FORCE_INLINE uint64_t rotated(uint64_t x, int n) { return x << n | x >> (64 - n); }

SNK_FORCE_INLINE sip sip_start()
{
    sip s;
    s.v0 = 0x736F6D6570736575u;
    s.v1 = 0x646F72616E646F6Du;
    s.v2 = 0x6C7967656E657261u;
    s.v3 = 0x7465646279746573u;
    return s;
}

SNK_FORCE_INLINE sip sip_round(sip s)
{
    sip r = s;
    r.v0 += r.v1;
    r.v2 += r.v3;
    r.v1 = rotated(r.v1, 13) ^ r.v0;
    r.v3 = rotated(r.v3, 16) ^ r.v2;
    r.v0 = rotated(r.v0, 32);
    r.v2 += r.v1;
    r.v0 += r.v3;
    r.v1 = rotated(r.v1, 17) ^ r.v2;
    r.v3 = rotated(r.v3, 21) ^ r.v0;
    r.v2 = rotated(r.v2, 32);
    return r;
}

SNK_FORCE_INLINE sip sip_word(sip s, uint64_t w)
{
    sip r = s;
    r.v3 ^= w;
    r = sip_round(r);
    r.v0 ^= w;
    return r;
}

// The last word: what is left of the bytes, fewer than eight, and how many there were in all
SNK_FORCE_INLINE int64_t sip_end(sip s, uint64_t left, size_t size)
{
    sip r = sip_word(s, left | static_cast<uint64_t>(size) << 56);
    r.v2 ^= 0xFF;
    r = sip_round(r);
    r = sip_round(r);
    r = sip_round(r);
    return snk_hash_fix(static_cast<int64_t>((r.v0 ^ r.v1) ^ (r.v2 ^ r.v3)));
}

// The n bytes at s, fewer than eight, as the low ones of a word
SNK_FORCE_INLINE uint64_t last_bytes(const char* s, size_t n)
{
    uint64_t w = 0;
    for (size_t i = n; i > 0; --i)
        w = w << 8 | low::load<uint8_t>(s, i - 1);
    return w;
}

// The hash of n bytes, one or more, and all of them or'ed together by words
struct hashed {
    int64_t hash;
    uint64_t seen;
};
SNK_FORCE_INLINE hashed hash_bytes(const char* s, size_t n)
{
    sip state = sip_start();
    hashed r;
    r.seen = 0;
    size_t at = 0;
    for (; n - at >= 8; at += 8) {
        const uint64_t w = low::load_little(s, at);
        r.seen |= w;
        state = sip_word(state, w);
    }
    const uint64_t left = last_bytes(low::at(s, at), n - at);
    r.seen |= left;
    r.hash = sip_end(state, left, n);
    return r;
}

}  // namespace snakehead::core::hash

using namespace snakehead::core::hash;

extern "C" {

int64_t snk_hash_double(double v)
{
    const uint64_t bits = low::bits_of(v);
    const uint64_t fraction = bits & 0xFFFFFFFFFFFFFu;
    const int exponent = static_cast<int>((bits >> 52) & 0x7FF);
    const bool negative = bits >> 63 != 0;
    if (exponent == 0x7FF)
        return fraction != 0 ? snk_hash_i64(static_cast<int64_t>(bits)) : negative ? -314159 : 314159;   // (a nan by its bits)
    // m * 2**(e - 1075): a power of two modulo 2**61 - 1 turns m's 61 bits round, 2**61 being 1
    const uint64_t m = exponent == 0 ? fraction : fraction | static_cast<uint64_t>(1) << 52;
    const int turn = ((exponent == 0 ? 1 : exponent) + 61 * 18 - 1075) % 61;
    const uint64_t h = (m << turn & snk_hash_prime) | m >> (61 - turn);
    return snk_hash_fix(negative ? -static_cast<int64_t>(h) : static_cast<int64_t>(h));
}

int64_t snk_hash_bytes(const char* s, size_t n) { return n == 0 ? 0 : hash_bytes(s, n).hash; }

int64_t snk_hash_text(const char* t, size_t n)
{
    if (n == 0)
        return 0;
    const hashed ascii = hash_bytes(t, n);
    if ((ascii.seen & 0x8080808080808080u) == 0)
        return ascii.hash;
    // the first byte of the largest code point says how wide each is
    uint8_t largest = 0;
    for (size_t i = 0; i < n; ++i) {
        const uint8_t b = low::load<uint8_t>(t, i);
        largest = b > largest ? b : largest;
    }
    const int width = largest < 0xC4 ? 8 : largest < 0xF0 ? 16 : 32;
    sip state = sip_start();
    uint64_t word = 0;
    int filled = 0;
    size_t size = 0;
    size_t at = 0;
    while (at < n) {
        const snk_utf8_point p = snk_utf8_decode(t, n, at);
        at = p.next;
        word |= static_cast<uint64_t>(p.code) << filled;
        filled += width;
        if (filled == 64) {
            state = sip_word(state, word);
            word = 0;
            filled = 0;
            size += 8;
        }
    }
    return sip_end(state, word, size + static_cast<size_t>(filled / 8));
}

}  // extern "C"
