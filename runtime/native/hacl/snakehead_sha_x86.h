/* SPDX-License-Identifier: MIT
 *
 * Snakehead's, not HACL*'s: the block functions of SHA-1 and SHA-256 by the SHA instructions of x86-64
 * processors that have them, asked when the program runs. Each gives false where they are missing, and
 * HACL*'s own C does the work. (tests/cases/std_hashlib_blocks.py compares the digests with CPython's.) */
#ifndef SNAKEHEAD_SHA_X86_H
#define SNAKEHEAD_SHA_X86_H

#include <stdbool.h>
#include <stdint.h>

#if defined(__x86_64__) && (defined(__GNUC__) || defined(__clang__)) && !defined(_MSC_VER)

#include <cpuid.h>
#include <immintrin.h>

#define SNAKEHEAD_SHA __attribute__((target("sha,sse4.1,ssse3")))

static inline bool snakehead_has_sha(void)
{
  static int known = 0; /* 1: no, 2: yes; every thread finds the same */
  int is = __atomic_load_n(&known, __ATOMIC_RELAXED);
  if (is == 0)
  {
    unsigned a, b, c, d;
    is = 1;
    if (__get_cpuid(1, &a, &b, &c, &d) && (c & (1U << 9)) != 0 && (c & (1U << 19)) != 0
        && __get_cpuid_count(7, 0, &a, &b, &c, &d) && (b & (1U << 29)) != 0)
      is = 2;
    __atomic_store_n(&known, is, __ATOMIC_RELAXED);
  }
  return is == 2;
}

#if defined(SNAKEHEAD_SHA_256)
static const uint32_t snakehead_k256[64] = {
  0x428a2f98U, 0x71374491U, 0xb5c0fbcfU, 0xe9b5dba5U, 0x3956c25bU, 0x59f111f1U, 0x923f82a4U, 0xab1c5ed5U,
  0xd807aa98U, 0x12835b01U, 0x243185beU, 0x550c7dc3U, 0x72be5d74U, 0x80deb1feU, 0x9bdc06a7U, 0xc19bf174U,
  0xe49b69c1U, 0xefbe4786U, 0x0fc19dc6U, 0x240ca1ccU, 0x2de92c6fU, 0x4a7484aaU, 0x5cb0a9dcU, 0x76f988daU,
  0x983e5152U, 0xa831c66dU, 0xb00327c8U, 0xbf597fc7U, 0xc6e00bf3U, 0xd5a79147U, 0x06ca6351U, 0x14292967U,
  0x27b70a85U, 0x2e1b2138U, 0x4d2c6dfcU, 0x53380d13U, 0x650a7354U, 0x766a0abbU, 0x81c2c92eU, 0x92722c85U,
  0xa2bfe8a1U, 0xa81a664bU, 0xc24b8b70U, 0xc76c51a3U, 0xd192e819U, 0xd6990624U, 0xf40e3585U, 0x106aa070U,
  0x19a4c116U, 0x1e376c08U, 0x2748774cU, 0x34b0bcb5U, 0x391c0cb3U, 0x4ed8aa4aU, 0x5b9cca4fU, 0x682e6ff3U,
  0x748f82eeU, 0x78a5636fU, 0x84c87814U, 0x8cc70208U, 0x90befffaU, 0xa4506cebU, 0xbef9a3f7U, 0xc67178f2U
};

SNAKEHEAD_SHA static bool snakehead_sha256(uint32_t *state, const uint8_t *data, uint32_t blocks)
{
  if (!snakehead_has_sha())
    return false;
  const __m128i bytes = _mm_set_epi64x(0x0c0d0e0f08090a0bLL, 0x0405060700010203LL);
  __m128i t = _mm_shuffle_epi32(_mm_loadu_si128((const __m128i *)(const void *)state), 0xB1);
  __m128i s1 = _mm_shuffle_epi32(_mm_loadu_si128((const __m128i *)(const void *)(state + 4)), 0x1B);
  __m128i s0 = _mm_alignr_epi8(t, s1, 8);
  s1 = _mm_blend_epi16(s1, t, 0xF0);
  for (; blocks != 0; blocks--, data += 64)
  {
    const __m128i was0 = s0, was1 = s1;
    __m128i m0 = _mm_shuffle_epi8(_mm_loadu_si128((const __m128i *)(const void *)data), bytes);
    __m128i m1 = _mm_shuffle_epi8(_mm_loadu_si128((const __m128i *)(const void *)(data + 16)), bytes);
    __m128i m2 = _mm_shuffle_epi8(_mm_loadu_si128((const __m128i *)(const void *)(data + 32)), bytes);
    __m128i m3 = _mm_shuffle_epi8(_mm_loadu_si128((const __m128i *)(const void *)(data + 48)), bytes);
#define SNAKEHEAD_ROUNDS(i, m) \
    t = _mm_add_epi32(m, _mm_loadu_si128((const __m128i *)(const void *)(snakehead_k256 + 4 * (i)))); \
    s1 = _mm_sha256rnds2_epu32(s1, s0, t); \
    s0 = _mm_sha256rnds2_epu32(s0, s1, _mm_shuffle_epi32(t, 0x0E));
#define SNAKEHEAD_NEXT(a, b, c, d) \
    a = _mm_sha256msg2_epu32(_mm_add_epi32(_mm_sha256msg1_epu32(a, b), _mm_alignr_epi8(d, c, 4)), d);
#define SNAKEHEAD_SIXTEEN(i) \
    SNAKEHEAD_NEXT(m0, m1, m2, m3) SNAKEHEAD_ROUNDS(i, m0) \
    SNAKEHEAD_NEXT(m1, m2, m3, m0) SNAKEHEAD_ROUNDS((i) + 1, m1) \
    SNAKEHEAD_NEXT(m2, m3, m0, m1) SNAKEHEAD_ROUNDS((i) + 2, m2) \
    SNAKEHEAD_NEXT(m3, m0, m1, m2) SNAKEHEAD_ROUNDS((i) + 3, m3)
    SNAKEHEAD_ROUNDS(0, m0)
    SNAKEHEAD_ROUNDS(1, m1)
    SNAKEHEAD_ROUNDS(2, m2)
    SNAKEHEAD_ROUNDS(3, m3)
    SNAKEHEAD_SIXTEEN(4)
    SNAKEHEAD_SIXTEEN(8)
    SNAKEHEAD_SIXTEEN(12)
#undef SNAKEHEAD_SIXTEEN
#undef SNAKEHEAD_NEXT
#undef SNAKEHEAD_ROUNDS
    s0 = _mm_add_epi32(s0, was0);
    s1 = _mm_add_epi32(s1, was1);
  }
  t = _mm_shuffle_epi32(s0, 0x1B);
  s1 = _mm_shuffle_epi32(s1, 0xB1);
  _mm_storeu_si128((__m128i *)(void *)state, _mm_blend_epi16(t, s1, 0xF0));
  _mm_storeu_si128((__m128i *)(void *)(state + 4), _mm_alignr_epi8(s1, t, 8));
  return true;
}
#endif

#if defined(SNAKEHEAD_SHA_1)
SNAKEHEAD_SHA static bool snakehead_sha1(uint32_t *state, const uint8_t *data, uint32_t blocks)
{
  if (!snakehead_has_sha())
    return false;
  const __m128i bytes = _mm_set_epi64x(0x0001020304050607LL, 0x08090a0b0c0d0e0fLL);
  __m128i abcd = _mm_shuffle_epi32(_mm_loadu_si128((const __m128i *)(const void *)state), 0x1B);
  __m128i e = _mm_set_epi32((int)state[4], 0, 0, 0);
  for (; blocks != 0; blocks--, data += 64)
  {
    const __m128i was = abcd, was_e = e;
    __m128i before;
    __m128i m0 = _mm_shuffle_epi8(_mm_loadu_si128((const __m128i *)(const void *)data), bytes);
    __m128i m1 = _mm_shuffle_epi8(_mm_loadu_si128((const __m128i *)(const void *)(data + 16)), bytes);
    __m128i m2 = _mm_shuffle_epi8(_mm_loadu_si128((const __m128i *)(const void *)(data + 32)), bytes);
    __m128i m3 = _mm_shuffle_epi8(_mm_loadu_si128((const __m128i *)(const void *)(data + 48)), bytes);
    e = _mm_add_epi32(e, m0);
    before = abcd;
    abcd = _mm_sha1rnds4_epu32(abcd, e, 0);
#define SNAKEHEAD_ROUNDS(m, f) \
    e = _mm_sha1nexte_epu32(before, m); \
    before = abcd; \
    abcd = _mm_sha1rnds4_epu32(abcd, e, f);
#define SNAKEHEAD_NEXT(a, b, c, d, f) \
    a = _mm_sha1msg2_epu32(_mm_xor_si128(_mm_sha1msg1_epu32(a, b), c), d); \
    SNAKEHEAD_ROUNDS(a, f)
    SNAKEHEAD_ROUNDS(m1, 0)
    SNAKEHEAD_ROUNDS(m2, 0)
    SNAKEHEAD_ROUNDS(m3, 0)
    SNAKEHEAD_NEXT(m0, m1, m2, m3, 0)
    SNAKEHEAD_NEXT(m1, m2, m3, m0, 1)
    SNAKEHEAD_NEXT(m2, m3, m0, m1, 1)
    SNAKEHEAD_NEXT(m3, m0, m1, m2, 1)
    SNAKEHEAD_NEXT(m0, m1, m2, m3, 1)
    SNAKEHEAD_NEXT(m1, m2, m3, m0, 1)
    SNAKEHEAD_NEXT(m2, m3, m0, m1, 2)
    SNAKEHEAD_NEXT(m3, m0, m1, m2, 2)
    SNAKEHEAD_NEXT(m0, m1, m2, m3, 2)
    SNAKEHEAD_NEXT(m1, m2, m3, m0, 2)
    SNAKEHEAD_NEXT(m2, m3, m0, m1, 2)
    SNAKEHEAD_NEXT(m3, m0, m1, m2, 3)
    SNAKEHEAD_NEXT(m0, m1, m2, m3, 3)
    SNAKEHEAD_NEXT(m1, m2, m3, m0, 3)
    SNAKEHEAD_NEXT(m2, m3, m0, m1, 3)
    SNAKEHEAD_NEXT(m3, m0, m1, m2, 3)
#undef SNAKEHEAD_NEXT
#undef SNAKEHEAD_ROUNDS
    e = _mm_sha1nexte_epu32(before, was_e);
    abcd = _mm_add_epi32(abcd, was);
  }
  _mm_storeu_si128((__m128i *)(void *)state, _mm_shuffle_epi32(abcd, 0x1B));
  state[4] = (uint32_t)_mm_extract_epi32(e, 3);
  return true;
}
#endif

#else /* another processor or compiler */

static inline bool snakehead_sha1(uint32_t *state, const uint8_t *data, uint32_t blocks)
{
  (void)state, (void)data, (void)blocks;
  return false;
}
static inline bool snakehead_sha256(uint32_t *state, const uint8_t *data, uint32_t blocks)
{
  (void)state, (void)data, (void)blocks;
  return false;
}

#endif
#endif
