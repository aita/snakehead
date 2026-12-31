// SPDX-License-Identifier: MIT AND PSF-2.0
// The runtime's core, hash(): CPython 3.14's values on a 64-bit platform, on every one
// (docs/design/c-core.md). A str's and a bytes' take the process's secret, as CPython's do (below).
//
// Adapted from CPython 3.14: the numbers' from Python/pyhash.c, the tuples' from Objects/tupleobject.c
// (tuple_hash) and Include/internal/pycore_tuple.h (its constants), the frozensets' from Objects/setobject.c
// (_shuffle_bits, frozenset_hash_impl): the 64-bit constants only, and a frozenset's live entries alone (no
// correction for empty and dummy slots). Copyright (c) 2001 Python Software Foundation; All
// Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE
// (snakehead/runtime/LICENSE-CPYTHON).
#pragma once

#include "snakehead/core/base.hpp"

extern "C" {

// A number's hash is its value modulo this prime, with its sign.
inline constexpr uint64_t snk_hash_prime = 0x1FFFFFFFFFFFFFFFu;   // 2**61 - 1
inline constexpr int64_t snk_hash_none = 0xFCA86420;

// -1 is never a hash: it is CPython's sign of an error, and -2 takes its place.
inline int64_t snk_hash_fix(int64_t h) { return h == -1 ? -2 : h; }

inline int64_t snk_hash_u64(uint64_t v) { return static_cast<int64_t>(v < snk_hash_prime ? v : v % snk_hash_prime); }
inline int64_t snk_hash_i64(int64_t v)
{
    const uint64_t u = static_cast<uint64_t>(v);
    if (u < snk_hash_prime)
        return v;
    const int64_t h = snk_hash_u64(v < 0 ? 0 - u : u);
    return snk_hash_fix(v < 0 ? -h : h);
}
// A float's, equal to that of an int of the same value; a nan gives 0.
int64_t snk_hash_double(double v);

// The secret of the hashes of texts and bytes (docs/design/core-tables.md, "The hashes, and their secret"): one of
// a process, drawn when the first of them is hashed, and never changed after. Nobody who chooses a program's keys
// can so make many of one hash. The two parts are independent, as a program may show its hash().
struct snk_hash_secret {
    uint64_t dict[4];   // of snk_hash_key_bytes: each has its top bit set, so the first tells whether there is a secret
    uint64_t sip[2];    // of snk_hash_bytes and snk_hash_text: SipHash's key
};
// The secret of a seed: hash() is then CPython's under PYTHONHASHSEED=seed.
snk_hash_secret snk_hash_secret_of_seed(uint32_t seed);
// The process's secret from here on. The host calls it once, from snk_rt_hash_secret and with its lock held. (Not
// there where the seed is a constant of the build.)
bool snk_hash_has_secret();
void snk_hash_set_secret(snk_hash_secret s);
// Asked of the host: to draw the secret (snk_hash_set_secret), unless another thread just did.
void snk_rt_hash_secret();

// hash(): SipHash-1-3 of n bytes, 0 for none.
int64_t snk_hash_bytes(const char* s, size_t n);
// The same of a text's code points as CPython keeps them, in one, two or four bytes each by the largest.
int64_t snk_hash_text(const char* t, size_t n);
// Of n bytes as a plain dict's key, every bit of it mixed. No program sees it, in a value or in an order, so another
// function may take its place.
uint64_t snk_hash_key_bytes(const char* s, size_t n);

// A tuple's: each element's hash in turn, from snk_hash_tuple_start on, then how many there were.
inline constexpr uint64_t snk_hash_tuple_start = 2870177450012600261u;
inline uint64_t snk_hash_tuple_add(uint64_t so_far, int64_t element)
{
    const uint64_t x = so_far + static_cast<uint64_t>(element) * 14029467366897019727u;
    return (x << 31 | x >> 33) * 11400714785074694791u;
}
inline int64_t snk_hash_tuple_end(uint64_t so_far, uint64_t n)
{
    const uint64_t x = so_far + (n ^ (snk_hash_tuple_start ^ 3527539u));
    return x == UINT64_MAX ? 1546275796 : static_cast<int64_t>(x);
}

// A frozenset's: its elements' hashes in any order, from 0 on, then how many there were.
inline uint64_t snk_hash_set_add(uint64_t so_far, int64_t element)
{
    const uint64_t h = static_cast<uint64_t>(element);
    return so_far ^ ((h ^ 89869747u) ^ (h << 16)) * 3644798167u;
}
inline int64_t snk_hash_set_end(uint64_t so_far, uint64_t n)
{
    uint64_t h = so_far ^ (n + 1) * 1927868237u;
    h ^= (h >> 11) ^ (h >> 25);
    h = h * 69069u + 907133923u;
    return h == UINT64_MAX ? 590923713 : static_cast<int64_t>(h);
}

}  // extern "C"
