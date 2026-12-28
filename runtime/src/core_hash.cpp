// SPDX-License-Identifier: MIT AND PSF-2.0
// The runtime's core, hash() of floats, bytes and texts, their secret, and a dict's own hash of bytes
// (snakehead/core/hash.hpp).
//
// Adapted from CPython 3.14's Python/pyhash.c (_Py_HashDouble, siphash13) and Python/bootstrap_hash.c
// (lcg_urandom): Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF
// License Agreement, with the rest of CPython's LICENSE (snakehead/runtime/LICENSE-CPYTHON). Changes: a
// float by its bits, without a loop; the bytes taken in words, a text's code points put into words as they
// are read, and the seed's bytes made a word at a time.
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

// -- the secret ------------------------------------------------------------------------------------

// The next eight bytes of CPython's generator for a seed (Python/bootstrap_hash.c, lcg_urandom), the first the
// lowest, and its state after them
struct seed_word {
    uint32_t state;
    uint64_t word;
};
constexpr seed_word draw_word(uint32_t state)
{
    seed_word r = {state, 0};
    for (int i = 0; i < 64; i += 8) {
        r.state = r.state * 214013u + 2531011u;
        r.word |= static_cast<uint64_t>((r.state >> 16) & 0xFF) << i;
    }
    return r;
}

constexpr uint64_t word_top = static_cast<uint64_t>(1) << 63;

// CPython takes the generator's first 16 bytes for SipHash, and zeros for the seed 0. The dicts' words are the next
// 32 bytes, and for 0 the digits of pi's fraction.
constexpr snk_hash_secret secret_of(uint32_t seed)
{
    if (seed == 0)
        return {{0x243F6A8885A308D3u | word_top, 0x13198A2E03707344u | word_top, 0xA4093822299F31D0u | word_top, 0x082EFA98EC4E6C89u | word_top}, {0, 0}};
    const seed_word a = draw_word(seed);
    const seed_word b = draw_word(a.state);
    const seed_word c = draw_word(b.state);
    const seed_word d = draw_word(c.state);
    const seed_word e = draw_word(d.state);
    const seed_word f = draw_word(e.state);
    return {{c.word | word_top, d.word | word_top, e.word | word_top, f.word | word_top}, {a.word, b.word}};
}

// Constant where the build says the seed (SNAKEHEAD_HASH_SEED), and on a microcontroller and WebAssembly, whose
// seed is 0; else nothing until the host has drawn it.
#if defined(SNAKEHEAD_HASH_SEED)
constexpr snk_hash_secret hash_secret = secret_of(SNAKEHEAD_HASH_SEED);
SNK_FORCE_INLINE bool secret_there() { return true; }
#elif defined(SNAKEHEAD_MCU) || defined(__wasm__)
constexpr snk_hash_secret hash_secret = secret_of(0);
SNK_FORCE_INLINE bool secret_there() { return true; }
#else
#define SNK_HASH_SECRET_DRAWN
static snk_hash_secret hash_secret;
// (whoever sees the first word sees the others, which were written before it)
SNK_FORCE_INLINE bool secret_there() { return low::atomic_load(&hash_secret.dict[0], low::Order::acquire) != 0; }
#endif

// -- hash() of bytes and texts -----------------------------------------------------------------------

// The state of a hash under way
struct sip {
    uint64_t v0, v1, v2, v3;
};

SNK_FORCE_INLINE uint64_t rotated(uint64_t x, int n) { return x << n | x >> (64 - n); }

SNK_FORCE_INLINE sip sip_start()
{
    sip s;
    s.v0 = 0x736F6D6570736575u ^ hash_secret.sip[0];
    s.v1 = 0x646F72616E646F6Du ^ hash_secret.sip[1];
    s.v2 = 0x6C7967656E657261u ^ hash_secret.sip[0];
    s.v3 = 0x7465646279746573u ^ hash_secret.sip[1];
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

// The hash of n bytes, one or more, the secret there, and all of them or'ed together by words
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

// -- a dict's own hash of bytes ------------------------------------------------------------------------

#if defined(SNAKEHEAD_MCU) || defined(__wasm__)

// No machine instruction multiplies to 128 bits there: FNV-1a, and splitmix64's finaliser over it
SNK_FORCE_INLINE uint64_t dict_key_of(const char* s, size_t n)
{
    uint64_t h = 0xCBF29CE484222325u;
    for (size_t i = 0; i < n; ++i)
        h = (h ^ low::load<uint8_t>(s, i)) * 0x100000001B3u;
    h = (h ^ h >> 30) * 0xBF58476D1CE4E5B9u;
    h = (h ^ h >> 27) * 0x94D049BB133111EBu;
    return h ^ h >> 31;
}

#else

// The two halves of a product, folded
SNK_FORCE_INLINE uint64_t fold_product(uint64_t a, uint64_t b)
{
    const low::Wide w = low::mul_wide(a, b);
    return w.lo ^ w.hi;
}

// Two words of the key, each under a word of the secret. Where one factor is 0, which a key of whole words can bring
// about by chance, the product forgets the other: so both are in the result once more.
SNK_FORCE_INLINE uint64_t fold_words(uint64_t a, uint64_t b)
{
    const uint64_t x = a ^ hash_secret.dict[0];
    const uint64_t y = b ^ hash_secret.dict[1];
    return fold_product(x, y) ^ x ^ y;
}

SNK_FORCE_INLINE uint64_t dict_key_of(const char* s, size_t n)
{
    uint64_t h;
    if (n < 8) {
        // (no word is full, so neither factor is 0: the secret's words have their top bits set)
        uint64_t a = 0;
        uint64_t b = 0;
        if (n >= 4) {
            a = low::load_at<uint32_t>(s, 0);
            b = low::load_at<uint32_t>(s, n - 4);
        } else if (n != 0) {
            a = static_cast<uint64_t>(low::load<uint8_t>(s, 0)) << 16 | static_cast<uint64_t>(low::load<uint8_t>(s, n >> 1)) << 8 | low::load<uint8_t>(s, n - 1);
        }
        h = fold_product(a ^ hash_secret.dict[0], b ^ hash_secret.dict[1]);
    } else {
        h = 0;
        for (size_t at = 0; n - at > 16; at += 16)
            h = fold_words(low::load_at<uint64_t>(s, at), low::load_at<uint64_t>(s, at + 8) ^ h);
        // the last 16 bytes, some of them again; of a key of 8 to 16 its first and its last 8
        h = fold_words(low::load_at<uint64_t>(s, n > 16 ? n - 16 : 0), low::load_at<uint64_t>(s, n - 8) ^ h);
    }
    return fold_product(h ^ hash_secret.dict[2], n ^ hash_secret.dict[3]);
}

#endif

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

snk_hash_secret snk_hash_secret_of_seed(uint32_t seed) { return secret_of(seed); }

#if defined(SNK_HASH_SECRET_DRAWN)
bool snk_hash_has_secret() { return secret_there(); }
void snk_hash_set_secret(snk_hash_secret s)
{
    hash_secret.dict[1] = s.dict[1];
    hash_secret.dict[2] = s.dict[2];
    hash_secret.dict[3] = s.dict[3];
    hash_secret.sip[0] = s.sip[0];
    hash_secret.sip[1] = s.sip[1];
    low::atomic_store(&hash_secret.dict[0], s.dict[0] | word_top, low::Order::release);
}
SNK_FORCE_INLINE void ask_for_secret() { snk_rt_hash_secret(); }
#undef SNK_HASH_SECRET_DRAWN
#else
SNK_FORCE_INLINE void ask_for_secret() {}
#endif

// The hash of a text that is not all ASCII. (Apart, so that the others' save no register for its loop.)
SNK_NOT_INLINE static int64_t hash_wide(const char* t, size_t n)
{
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

// The first hash of a process, which asks for the secret: a call at the end of each function below, so that no
// other hash saves a register for it
SNK_OUT static int64_t first_bytes(const char* s, size_t n)
{
    ask_for_secret();
    return snk_hash_bytes(s, n);
}
SNK_OUT static int64_t first_text(const char* t, size_t n)
{
    ask_for_secret();
    return snk_hash_text(t, n);
}
SNK_OUT static uint64_t first_key(const char* s, size_t n)
{
    ask_for_secret();
    return snk_hash_key_bytes(s, n);
}

int64_t snk_hash_bytes(const char* s, size_t n)
{
    if (n == 0)
        return 0;
    if (!secret_there()) [[unlikely]]
        return first_bytes(s, n);
    return hash_bytes(s, n).hash;
}

uint64_t snk_hash_key_bytes(const char* s, size_t n)
{
    if (!secret_there()) [[unlikely]]
        return first_key(s, n);
    return dict_key_of(s, n);
}

int64_t snk_hash_text(const char* t, size_t n)
{
    if (n == 0)
        return 0;
    if (!secret_there()) [[unlikely]]
        return first_text(t, n);
    const hashed ascii = hash_bytes(t, n);
    return (ascii.seen & 0x8080808080808080u) == 0 ? ascii.hash : hash_wide(t, n);
}

}  // extern "C"
