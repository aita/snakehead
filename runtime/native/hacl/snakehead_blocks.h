/* SPDX-License-Identifier: MIT
 *
 * Snakehead's, not HACL*'s: the block functions of MD5, SHA-512 and SHA-3, their steps written out for the compiler
 * to keep in registers; SHA-512's and SHA-3's with the BMI instructions of x86-64 processors that have them, asked when
 * the program runs. Each gives false where HACL*'s own C is to do the work. (tests/cases/std_hashlib_blocks.py compares the digests with CPython's.) */
#ifndef SNAKEHEAD_BLOCKS_H
#define SNAKEHEAD_BLOCKS_H

#include <stdbool.h>
#include <stdint.h>

#if defined(__x86_64__) && (defined(__GNUC__) || defined(__clang__)) && !defined(_MSC_VER)
#define SNAKEHEAD_BMI __attribute__((target("bmi,bmi2")))
#include <cpuid.h>
static inline bool snakehead_has_bmi(void)
{
  static int known = 0; /* 1: no, 2: yes; every thread finds the same */
  int is = __atomic_load_n(&known, __ATOMIC_RELAXED);
  if (is == 0)
  {
    unsigned a, b, c, d;
    is = __get_cpuid_count(7, 0, &a, &b, &c, &d) && (b & (1U << 3)) != 0 && (b & (1U << 8)) != 0 ? 2 : 1;
    __atomic_store_n(&known, is, __ATOMIC_RELAXED);
  }
  return is == 2;
}
#endif
#if defined(__GNUC__) || defined(__clang__)
#define SNAKEHEAD_ALWAYS static inline __attribute__((always_inline))
#else
#define SNAKEHEAD_ALWAYS static inline
#endif

/* what was added to x so far is added first: a compiler that orders the sums anew makes the step wait for it */
#if defined(__GNUC__) || defined(__clang__)
#define SNAKEHEAD_FIRST(x) __asm__("" : "+r"(x));
#else
#define SNAKEHEAD_FIRST(x)
#endif

#if defined(SNAKEHEAD_MD5)
static inline uint32_t snakehead_md5_word(const uint8_t *p)
{
  return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}

static bool snakehead_md5(uint32_t *state, const uint8_t *data, uint32_t blocks)
{
#if defined(__OPTIMIZE_SIZE__)
  (void)state, (void)data, (void)blocks;
  return false;
#else
  uint32_t a = state[0], b = state[1], c = state[2], d = state[3];
#define SNAKEHEAD_MD5_STEP(a, b, f, g, r, k) \
    a += x[g] + k; \
    SNAKEHEAD_FIRST(a) \
    a += (f); \
    a = (a << r | a >> (32 - r)) + b;
#define SNAKEHEAD_MD5_F(a, b, c, d, g, r, k) SNAKEHEAD_MD5_STEP(a, b, d ^ (b & (c ^ d)), g, r, k)
/* (the two halves of G share no bit: as a sum the one that waits for b comes last) */
#define SNAKEHEAD_MD5_G(a, b, c, d, g, r, k) \
    a += x[g] + k; \
    SNAKEHEAD_FIRST(a) \
    a += c & ~d; \
    SNAKEHEAD_FIRST(a) \
    a += d & b; \
    a = (a << r | a >> (32 - r)) + b;
#define SNAKEHEAD_MD5_H(a, b, c, d, g, r, k) SNAKEHEAD_MD5_STEP(a, b, b ^ (c ^ d), g, r, k)
#define SNAKEHEAD_MD5_I(a, b, c, d, g, r, k) SNAKEHEAD_MD5_STEP(a, b, c ^ (b | ~d), g, r, k)
  for (; blocks != 0; blocks--, data += 64)
  {
    const uint32_t was_a = a, was_b = b, was_c = c, was_d = d;
    uint32_t x[16];
    for (int i = 0; i < 16; i++)
      x[i] = snakehead_md5_word(data + 4 * i);
    SNAKEHEAD_MD5_F(a, b, c, d, 0, 7, 0xd76aa478U)
    SNAKEHEAD_MD5_F(d, a, b, c, 1, 12, 0xe8c7b756U)
    SNAKEHEAD_MD5_F(c, d, a, b, 2, 17, 0x242070dbU)
    SNAKEHEAD_MD5_F(b, c, d, a, 3, 22, 0xc1bdceeeU)
    SNAKEHEAD_MD5_F(a, b, c, d, 4, 7, 0xf57c0fafU)
    SNAKEHEAD_MD5_F(d, a, b, c, 5, 12, 0x4787c62aU)
    SNAKEHEAD_MD5_F(c, d, a, b, 6, 17, 0xa8304613U)
    SNAKEHEAD_MD5_F(b, c, d, a, 7, 22, 0xfd469501U)
    SNAKEHEAD_MD5_F(a, b, c, d, 8, 7, 0x698098d8U)
    SNAKEHEAD_MD5_F(d, a, b, c, 9, 12, 0x8b44f7afU)
    SNAKEHEAD_MD5_F(c, d, a, b, 10, 17, 0xffff5bb1U)
    SNAKEHEAD_MD5_F(b, c, d, a, 11, 22, 0x895cd7beU)
    SNAKEHEAD_MD5_F(a, b, c, d, 12, 7, 0x6b901122U)
    SNAKEHEAD_MD5_F(d, a, b, c, 13, 12, 0xfd987193U)
    SNAKEHEAD_MD5_F(c, d, a, b, 14, 17, 0xa679438eU)
    SNAKEHEAD_MD5_F(b, c, d, a, 15, 22, 0x49b40821U)
    SNAKEHEAD_MD5_G(a, b, c, d, 1, 5, 0xf61e2562U)
    SNAKEHEAD_MD5_G(d, a, b, c, 6, 9, 0xc040b340U)
    SNAKEHEAD_MD5_G(c, d, a, b, 11, 14, 0x265e5a51U)
    SNAKEHEAD_MD5_G(b, c, d, a, 0, 20, 0xe9b6c7aaU)
    SNAKEHEAD_MD5_G(a, b, c, d, 5, 5, 0xd62f105dU)
    SNAKEHEAD_MD5_G(d, a, b, c, 10, 9, 0x02441453U)
    SNAKEHEAD_MD5_G(c, d, a, b, 15, 14, 0xd8a1e681U)
    SNAKEHEAD_MD5_G(b, c, d, a, 4, 20, 0xe7d3fbc8U)
    SNAKEHEAD_MD5_G(a, b, c, d, 9, 5, 0x21e1cde6U)
    SNAKEHEAD_MD5_G(d, a, b, c, 14, 9, 0xc33707d6U)
    SNAKEHEAD_MD5_G(c, d, a, b, 3, 14, 0xf4d50d87U)
    SNAKEHEAD_MD5_G(b, c, d, a, 8, 20, 0x455a14edU)
    SNAKEHEAD_MD5_G(a, b, c, d, 13, 5, 0xa9e3e905U)
    SNAKEHEAD_MD5_G(d, a, b, c, 2, 9, 0xfcefa3f8U)
    SNAKEHEAD_MD5_G(c, d, a, b, 7, 14, 0x676f02d9U)
    SNAKEHEAD_MD5_G(b, c, d, a, 12, 20, 0x8d2a4c8aU)
    SNAKEHEAD_MD5_H(a, b, c, d, 5, 4, 0xfffa3942U)
    SNAKEHEAD_MD5_H(d, a, b, c, 8, 11, 0x8771f681U)
    SNAKEHEAD_MD5_H(c, d, a, b, 11, 16, 0x6d9d6122U)
    SNAKEHEAD_MD5_H(b, c, d, a, 14, 23, 0xfde5380cU)
    SNAKEHEAD_MD5_H(a, b, c, d, 1, 4, 0xa4beea44U)
    SNAKEHEAD_MD5_H(d, a, b, c, 4, 11, 0x4bdecfa9U)
    SNAKEHEAD_MD5_H(c, d, a, b, 7, 16, 0xf6bb4b60U)
    SNAKEHEAD_MD5_H(b, c, d, a, 10, 23, 0xbebfbc70U)
    SNAKEHEAD_MD5_H(a, b, c, d, 13, 4, 0x289b7ec6U)
    SNAKEHEAD_MD5_H(d, a, b, c, 0, 11, 0xeaa127faU)
    SNAKEHEAD_MD5_H(c, d, a, b, 3, 16, 0xd4ef3085U)
    SNAKEHEAD_MD5_H(b, c, d, a, 6, 23, 0x04881d05U)
    SNAKEHEAD_MD5_H(a, b, c, d, 9, 4, 0xd9d4d039U)
    SNAKEHEAD_MD5_H(d, a, b, c, 12, 11, 0xe6db99e5U)
    SNAKEHEAD_MD5_H(c, d, a, b, 15, 16, 0x1fa27cf8U)
    SNAKEHEAD_MD5_H(b, c, d, a, 2, 23, 0xc4ac5665U)
    SNAKEHEAD_MD5_I(a, b, c, d, 0, 6, 0xf4292244U)
    SNAKEHEAD_MD5_I(d, a, b, c, 7, 10, 0x432aff97U)
    SNAKEHEAD_MD5_I(c, d, a, b, 14, 15, 0xab9423a7U)
    SNAKEHEAD_MD5_I(b, c, d, a, 5, 21, 0xfc93a039U)
    SNAKEHEAD_MD5_I(a, b, c, d, 12, 6, 0x655b59c3U)
    SNAKEHEAD_MD5_I(d, a, b, c, 3, 10, 0x8f0ccc92U)
    SNAKEHEAD_MD5_I(c, d, a, b, 10, 15, 0xffeff47dU)
    SNAKEHEAD_MD5_I(b, c, d, a, 1, 21, 0x85845dd1U)
    SNAKEHEAD_MD5_I(a, b, c, d, 8, 6, 0x6fa87e4fU)
    SNAKEHEAD_MD5_I(d, a, b, c, 15, 10, 0xfe2ce6e0U)
    SNAKEHEAD_MD5_I(c, d, a, b, 6, 15, 0xa3014314U)
    SNAKEHEAD_MD5_I(b, c, d, a, 13, 21, 0x4e0811a1U)
    SNAKEHEAD_MD5_I(a, b, c, d, 4, 6, 0xf7537e82U)
    SNAKEHEAD_MD5_I(d, a, b, c, 11, 10, 0xbd3af235U)
    SNAKEHEAD_MD5_I(c, d, a, b, 2, 15, 0x2ad7d2bbU)
    SNAKEHEAD_MD5_I(b, c, d, a, 9, 21, 0xeb86d391U)
    a += was_a;
    b += was_b;
    c += was_c;
    d += was_d;
  }
#undef SNAKEHEAD_MD5_STEP
#undef SNAKEHEAD_MD5_F
#undef SNAKEHEAD_MD5_G
#undef SNAKEHEAD_MD5_H
#undef SNAKEHEAD_MD5_I
  state[0] = a;
  state[1] = b;
  state[2] = c;
  state[3] = d;
  return true;
#endif
}
#endif

#if defined(SNAKEHEAD_SHA_512)
#if defined(SNAKEHEAD_BMI)
static const uint64_t snakehead_k512[80] = {
  0x428a2f98d728ae22ULL, 0x7137449123ef65cdULL, 0xb5c0fbcfec4d3b2fULL, 0xe9b5dba58189dbbcULL,
  0x3956c25bf348b538ULL, 0x59f111f1b605d019ULL, 0x923f82a4af194f9bULL, 0xab1c5ed5da6d8118ULL,
  0xd807aa98a3030242ULL, 0x12835b0145706fbeULL, 0x243185be4ee4b28cULL, 0x550c7dc3d5ffb4e2ULL,
  0x72be5d74f27b896fULL, 0x80deb1fe3b1696b1ULL, 0x9bdc06a725c71235ULL, 0xc19bf174cf692694ULL,
  0xe49b69c19ef14ad2ULL, 0xefbe4786384f25e3ULL, 0x0fc19dc68b8cd5b5ULL, 0x240ca1cc77ac9c65ULL,
  0x2de92c6f592b0275ULL, 0x4a7484aa6ea6e483ULL, 0x5cb0a9dcbd41fbd4ULL, 0x76f988da831153b5ULL,
  0x983e5152ee66dfabULL, 0xa831c66d2db43210ULL, 0xb00327c898fb213fULL, 0xbf597fc7beef0ee4ULL,
  0xc6e00bf33da88fc2ULL, 0xd5a79147930aa725ULL, 0x06ca6351e003826fULL, 0x142929670a0e6e70ULL,
  0x27b70a8546d22ffcULL, 0x2e1b21385c26c926ULL, 0x4d2c6dfc5ac42aedULL, 0x53380d139d95b3dfULL,
  0x650a73548baf63deULL, 0x766a0abb3c77b2a8ULL, 0x81c2c92e47edaee6ULL, 0x92722c851482353bULL,
  0xa2bfe8a14cf10364ULL, 0xa81a664bbc423001ULL, 0xc24b8b70d0f89791ULL, 0xc76c51a30654be30ULL,
  0xd192e819d6ef5218ULL, 0xd69906245565a910ULL, 0xf40e35855771202aULL, 0x106aa07032bbd1b8ULL,
  0x19a4c116b8d2d0c8ULL, 0x1e376c085141ab53ULL, 0x2748774cdf8eeb99ULL, 0x34b0bcb5e19b48a8ULL,
  0x391c0cb3c5c95a63ULL, 0x4ed8aa4ae3418acbULL, 0x5b9cca4f7763e373ULL, 0x682e6ff3d6b2b8a3ULL,
  0x748f82ee5defb2fcULL, 0x78a5636f43172f60ULL, 0x84c87814a1f0ab72ULL, 0x8cc702081a6439ecULL,
  0x90befffa23631e28ULL, 0xa4506cebde82bde9ULL, 0xbef9a3f7b2c67915ULL, 0xc67178f2e372532bULL,
  0xca273eceea26619cULL, 0xd186b8c721c0c207ULL, 0xeada7dd6cde0eb1eULL, 0xf57d4f7fee6ed178ULL,
  0x06f067aa72176fbaULL, 0x0a637dc5a2c898a6ULL, 0x113f9804bef90daeULL, 0x1b710b35131c471bULL,
  0x28db77f523047d84ULL, 0x32caab7b40c72493ULL, 0x3c9ebe0a15c9bebcULL, 0x431d67c49c100d4cULL,
  0x4cc5d4becb3e42b6ULL, 0x597f299cfc657e2aULL, 0x5fcb6fab3ad6faecULL, 0x6c44198c4a475817ULL
};

#define SNAKEHEAD_R64(x, n) ((x) >> (n) | (x) << (64 - (n)))

SNAKEHEAD_ALWAYS void snakehead_sha512_steps(uint64_t *state, const uint8_t *data, uint32_t blocks)
{
  uint64_t a = state[0], b = state[1], c = state[2], d = state[3], e = state[4], f = state[5], g = state[6], h = state[7];
#define SNAKEHEAD_STEP(a, b, c, d, e, f, g, h, i, w) \
    h += k[i] + (w); \
    SNAKEHEAD_FIRST(h) \
    h += g ^ (e & (f ^ g)); \
    SNAKEHEAD_FIRST(h) \
    h += SNAKEHEAD_R64(e, 14) ^ SNAKEHEAD_R64(e, 18) ^ SNAKEHEAD_R64(e, 41); \
    d += h; \
    h += SNAKEHEAD_R64(a, 28) ^ SNAKEHEAD_R64(a, 34) ^ SNAKEHEAD_R64(a, 39); \
    SNAKEHEAD_FIRST(h) \
    h += (a & b) + (c & (a ^ b));
#define SNAKEHEAD_NEXT(i) \
    (w[i] += (SNAKEHEAD_R64(w[(i + 1) & 15], 1) ^ SNAKEHEAD_R64(w[(i + 1) & 15], 8) ^ w[(i + 1) & 15] >> 7) + w[(i + 9) & 15] \
             + (SNAKEHEAD_R64(w[(i + 14) & 15], 19) ^ SNAKEHEAD_R64(w[(i + 14) & 15], 61) ^ w[(i + 14) & 15] >> 6))
#define SNAKEHEAD_EIGHT(i, W) \
    SNAKEHEAD_STEP(a, b, c, d, e, f, g, h, i, W(i)) \
    SNAKEHEAD_STEP(h, a, b, c, d, e, f, g, i + 1, W((i + 1))) \
    SNAKEHEAD_STEP(g, h, a, b, c, d, e, f, i + 2, W((i + 2))) \
    SNAKEHEAD_STEP(f, g, h, a, b, c, d, e, i + 3, W((i + 3))) \
    SNAKEHEAD_STEP(e, f, g, h, a, b, c, d, i + 4, W((i + 4))) \
    SNAKEHEAD_STEP(d, e, f, g, h, a, b, c, i + 5, W((i + 5))) \
    SNAKEHEAD_STEP(c, d, e, f, g, h, a, b, i + 6, W((i + 6))) \
    SNAKEHEAD_STEP(b, c, d, e, f, g, h, a, i + 7, W((i + 7)))
#define SNAKEHEAD_GIVEN(i) w[i]
  for (; blocks != 0; blocks--, data += 128)
  {
    const uint64_t was[8] = { a, b, c, d, e, f, g, h };
    const uint64_t *k = snakehead_k512;
    uint64_t w[16];
    for (int i = 0; i < 16; i++)
    {
      const uint8_t *const p = data + 8 * i;
      w[i] = (uint64_t)p[0] << 56 | (uint64_t)p[1] << 48 | (uint64_t)p[2] << 40 | (uint64_t)p[3] << 32
             | (uint64_t)p[4] << 24 | (uint64_t)p[5] << 16 | (uint64_t)p[6] << 8 | (uint64_t)p[7];
    }
    SNAKEHEAD_EIGHT(0, SNAKEHEAD_GIVEN)
    SNAKEHEAD_EIGHT(8, SNAKEHEAD_GIVEN)
    for (int round = 0; round < 4; round++)
    {
      k += 16;
      SNAKEHEAD_EIGHT(0, SNAKEHEAD_NEXT)
      SNAKEHEAD_EIGHT(8, SNAKEHEAD_NEXT)
    }
    a += was[0];
    b += was[1];
    c += was[2];
    d += was[3];
    e += was[4];
    f += was[5];
    g += was[6];
    h += was[7];
  }
#undef SNAKEHEAD_STEP
#undef SNAKEHEAD_NEXT
#undef SNAKEHEAD_EIGHT
#undef SNAKEHEAD_GIVEN
  state[0] = a;
  state[1] = b;
  state[2] = c;
  state[3] = d;
  state[4] = e;
  state[5] = f;
  state[6] = g;
  state[7] = h;
}
SNAKEHEAD_BMI static void snakehead_sha512_bmi(uint64_t *state, const uint8_t *data, uint32_t blocks) { snakehead_sha512_steps(state, data, blocks); }
#endif
static inline bool snakehead_sha512(uint64_t *state, const uint8_t *data, uint32_t blocks)
{
#if defined(SNAKEHEAD_BMI)
  if (snakehead_has_bmi())
  {
    snakehead_sha512_bmi(state, data, blocks);
    return true;
  }
#endif
  (void)state, (void)data, (void)blocks;
  return false;
}
#endif
#if defined(SNAKEHEAD_SHA_3)
static const uint64_t snakehead_keccak_rounds[24] = {
  0x0000000000000001ULL, 0x0000000000008082ULL, 0x800000000000808aULL, 0x8000000080008000ULL,
  0x000000000000808bULL, 0x0000000080000001ULL, 0x8000000080008081ULL, 0x8000000000008009ULL,
  0x000000000000008aULL, 0x0000000000000088ULL, 0x0000000080008009ULL, 0x000000008000000aULL,
  0x000000008000808bULL, 0x800000000000008bULL, 0x8000000000008089ULL, 0x8000000000008003ULL,
  0x8000000000008002ULL, 0x8000000000000080ULL, 0x000000000000800aULL, 0x800000008000000aULL,
  0x8000000080008081ULL, 0x8000000000008080ULL, 0x0000000080000001ULL, 0x8000000080008008ULL
};
#define SNAKEHEAD_L64(x, n) ((x) << (n) | (x) >> (64 - (n)))

SNAKEHEAD_ALWAYS void snakehead_keccak_steps(uint64_t *s)
{
  uint64_t a0 = s[0], a1 = s[1], a2 = s[2], a3 = s[3], a4 = s[4], a5 = s[5], a6 = s[6], a7 = s[7], a8 = s[8], a9 = s[9], a10 = s[10], a11 = s[11], a12 = s[12], a13 = s[13], a14 = s[14], a15 = s[15], a16 = s[16], a17 = s[17], a18 = s[18], a19 = s[19], a20 = s[20], a21 = s[21], a22 = s[22], a23 = s[23], a24 = s[24];
  uint64_t e0, e1, e2, e3, e4, e5, e6, e7, e8, e9, e10, e11, e12, e13, e14, e15, e16, e17, e18, e19, e20, e21, e22, e23, e24, c0, c1, c2, c3, c4, d0, d1, d2, d3, d4;
  for (int i = 0; i < 24; i += 2)
  {
    c0 = a0 ^ a5 ^ a10 ^ a15 ^ a20;
    c1 = a1 ^ a6 ^ a11 ^ a16 ^ a21;
    c2 = a2 ^ a7 ^ a12 ^ a17 ^ a22;
    c3 = a3 ^ a8 ^ a13 ^ a18 ^ a23;
    c4 = a4 ^ a9 ^ a14 ^ a19 ^ a24;
    d0 = c4 ^ SNAKEHEAD_L64(c1, 1);
    d1 = c0 ^ SNAKEHEAD_L64(c2, 1);
    d2 = c1 ^ SNAKEHEAD_L64(c3, 1);
    d3 = c2 ^ SNAKEHEAD_L64(c4, 1);
    d4 = c3 ^ SNAKEHEAD_L64(c0, 1);
    c0 = a0 ^ d0;
    c1 = SNAKEHEAD_L64(a6 ^ d1, 44);
    c2 = SNAKEHEAD_L64(a12 ^ d2, 43);
    c3 = SNAKEHEAD_L64(a18 ^ d3, 21);
    c4 = SNAKEHEAD_L64(a24 ^ d4, 14);
    e0 = c0 ^ (~c1 & c2) ^ snakehead_keccak_rounds[i];
    e1 = c1 ^ (~c2 & c3);
    e2 = c2 ^ (~c3 & c4);
    e3 = c3 ^ (~c4 & c0);
    e4 = c4 ^ (~c0 & c1);
    c0 = SNAKEHEAD_L64(a3 ^ d3, 28);
    c1 = SNAKEHEAD_L64(a9 ^ d4, 20);
    c2 = SNAKEHEAD_L64(a10 ^ d0, 3);
    c3 = SNAKEHEAD_L64(a16 ^ d1, 45);
    c4 = SNAKEHEAD_L64(a22 ^ d2, 61);
    e5 = c0 ^ (~c1 & c2);
    e6 = c1 ^ (~c2 & c3);
    e7 = c2 ^ (~c3 & c4);
    e8 = c3 ^ (~c4 & c0);
    e9 = c4 ^ (~c0 & c1);
    c0 = SNAKEHEAD_L64(a1 ^ d1, 1);
    c1 = SNAKEHEAD_L64(a7 ^ d2, 6);
    c2 = SNAKEHEAD_L64(a13 ^ d3, 25);
    c3 = SNAKEHEAD_L64(a19 ^ d4, 8);
    c4 = SNAKEHEAD_L64(a20 ^ d0, 18);
    e10 = c0 ^ (~c1 & c2);
    e11 = c1 ^ (~c2 & c3);
    e12 = c2 ^ (~c3 & c4);
    e13 = c3 ^ (~c4 & c0);
    e14 = c4 ^ (~c0 & c1);
    c0 = SNAKEHEAD_L64(a4 ^ d4, 27);
    c1 = SNAKEHEAD_L64(a5 ^ d0, 36);
    c2 = SNAKEHEAD_L64(a11 ^ d1, 10);
    c3 = SNAKEHEAD_L64(a17 ^ d2, 15);
    c4 = SNAKEHEAD_L64(a23 ^ d3, 56);
    e15 = c0 ^ (~c1 & c2);
    e16 = c1 ^ (~c2 & c3);
    e17 = c2 ^ (~c3 & c4);
    e18 = c3 ^ (~c4 & c0);
    e19 = c4 ^ (~c0 & c1);
    c0 = SNAKEHEAD_L64(a2 ^ d2, 62);
    c1 = SNAKEHEAD_L64(a8 ^ d3, 55);
    c2 = SNAKEHEAD_L64(a14 ^ d4, 39);
    c3 = SNAKEHEAD_L64(a15 ^ d0, 41);
    c4 = SNAKEHEAD_L64(a21 ^ d1, 2);
    e20 = c0 ^ (~c1 & c2);
    e21 = c1 ^ (~c2 & c3);
    e22 = c2 ^ (~c3 & c4);
    e23 = c3 ^ (~c4 & c0);
    e24 = c4 ^ (~c0 & c1);
    c0 = e0 ^ e5 ^ e10 ^ e15 ^ e20;
    c1 = e1 ^ e6 ^ e11 ^ e16 ^ e21;
    c2 = e2 ^ e7 ^ e12 ^ e17 ^ e22;
    c3 = e3 ^ e8 ^ e13 ^ e18 ^ e23;
    c4 = e4 ^ e9 ^ e14 ^ e19 ^ e24;
    d0 = c4 ^ SNAKEHEAD_L64(c1, 1);
    d1 = c0 ^ SNAKEHEAD_L64(c2, 1);
    d2 = c1 ^ SNAKEHEAD_L64(c3, 1);
    d3 = c2 ^ SNAKEHEAD_L64(c4, 1);
    d4 = c3 ^ SNAKEHEAD_L64(c0, 1);
    c0 = e0 ^ d0;
    c1 = SNAKEHEAD_L64(e6 ^ d1, 44);
    c2 = SNAKEHEAD_L64(e12 ^ d2, 43);
    c3 = SNAKEHEAD_L64(e18 ^ d3, 21);
    c4 = SNAKEHEAD_L64(e24 ^ d4, 14);
    a0 = c0 ^ (~c1 & c2) ^ snakehead_keccak_rounds[i + 1];
    a1 = c1 ^ (~c2 & c3);
    a2 = c2 ^ (~c3 & c4);
    a3 = c3 ^ (~c4 & c0);
    a4 = c4 ^ (~c0 & c1);
    c0 = SNAKEHEAD_L64(e3 ^ d3, 28);
    c1 = SNAKEHEAD_L64(e9 ^ d4, 20);
    c2 = SNAKEHEAD_L64(e10 ^ d0, 3);
    c3 = SNAKEHEAD_L64(e16 ^ d1, 45);
    c4 = SNAKEHEAD_L64(e22 ^ d2, 61);
    a5 = c0 ^ (~c1 & c2);
    a6 = c1 ^ (~c2 & c3);
    a7 = c2 ^ (~c3 & c4);
    a8 = c3 ^ (~c4 & c0);
    a9 = c4 ^ (~c0 & c1);
    c0 = SNAKEHEAD_L64(e1 ^ d1, 1);
    c1 = SNAKEHEAD_L64(e7 ^ d2, 6);
    c2 = SNAKEHEAD_L64(e13 ^ d3, 25);
    c3 = SNAKEHEAD_L64(e19 ^ d4, 8);
    c4 = SNAKEHEAD_L64(e20 ^ d0, 18);
    a10 = c0 ^ (~c1 & c2);
    a11 = c1 ^ (~c2 & c3);
    a12 = c2 ^ (~c3 & c4);
    a13 = c3 ^ (~c4 & c0);
    a14 = c4 ^ (~c0 & c1);
    c0 = SNAKEHEAD_L64(e4 ^ d4, 27);
    c1 = SNAKEHEAD_L64(e5 ^ d0, 36);
    c2 = SNAKEHEAD_L64(e11 ^ d1, 10);
    c3 = SNAKEHEAD_L64(e17 ^ d2, 15);
    c4 = SNAKEHEAD_L64(e23 ^ d3, 56);
    a15 = c0 ^ (~c1 & c2);
    a16 = c1 ^ (~c2 & c3);
    a17 = c2 ^ (~c3 & c4);
    a18 = c3 ^ (~c4 & c0);
    a19 = c4 ^ (~c0 & c1);
    c0 = SNAKEHEAD_L64(e2 ^ d2, 62);
    c1 = SNAKEHEAD_L64(e8 ^ d3, 55);
    c2 = SNAKEHEAD_L64(e14 ^ d4, 39);
    c3 = SNAKEHEAD_L64(e15 ^ d0, 41);
    c4 = SNAKEHEAD_L64(e21 ^ d1, 2);
    a20 = c0 ^ (~c1 & c2);
    a21 = c1 ^ (~c2 & c3);
    a22 = c2 ^ (~c3 & c4);
    a23 = c3 ^ (~c4 & c0);
    a24 = c4 ^ (~c0 & c1);
  }
  s[0] = a0;
  s[1] = a1;
  s[2] = a2;
  s[3] = a3;
  s[4] = a4;
  s[5] = a5;
  s[6] = a6;
  s[7] = a7;
  s[8] = a8;
  s[9] = a9;
  s[10] = a10;
  s[11] = a11;
  s[12] = a12;
  s[13] = a13;
  s[14] = a14;
  s[15] = a15;
  s[16] = a16;
  s[17] = a17;
  s[18] = a18;
  s[19] = a19;
  s[20] = a20;
  s[21] = a21;
  s[22] = a22;
  s[23] = a23;
  s[24] = a24;
}
#if defined(SNAKEHEAD_BMI)
SNAKEHEAD_BMI static void snakehead_keccak_bmi(uint64_t *s) { snakehead_keccak_steps(s); }
#endif
static bool snakehead_keccak(uint64_t *s)
{
#if defined(__OPTIMIZE_SIZE__)
  (void)s;
  return false;
#else
#if defined(SNAKEHEAD_BMI)
  if (snakehead_has_bmi())
  {
    snakehead_keccak_bmi(s);
    return true;
  }
#endif
  snakehead_keccak_steps(s);
  return true;
#endif
}
#endif
#endif
