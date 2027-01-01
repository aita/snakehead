/* SPDX-License-Identifier: MIT
 *
 * Snakehead's, not HACL*'s: the block functions of MD5, SHA-1, SHA-256 and SHA-512 by the system's OpenSSL, whose assembly is
 * faster than any C, where the running system has it. Nothing is linked: the program needs no OpenSSL, and without one
 * HACL*'s C does the work. libcrypto is loaded once a megabyte was hashed, which takes as long as loading it.
 *
 * What is called are the *_Update() functions of a context whose buffer is empty: they do whole blocks at once, from the state
 * at the context's start, where OpenSSL's headers have it since 0.9. A first call is compared with the C's. */
#ifndef SNAKEHEAD_OPENSSL_H
#define SNAKEHEAD_OPENSSL_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#if defined(__linux__) && !defined(__ANDROID__) && !defined(SNAKEHEAD_NO_OPENSSL) && (defined(__x86_64__) || defined(__aarch64__))

#include <dlfcn.h>
#include <string.h>

typedef int (*snakehead_openssl_update)(void *context, const void *data, size_t size);
typedef struct
{
  snakehead_openssl_update update; /* null: there is none */
  int known;                       /* 0: not looked for, 1: looked for */
  size_t seen;                     /* the bytes hashed before */
} snakehead_openssl_function;

/* the blocks through OpenSSL's function; words: the bytes of the state */
static inline void snakehead_openssl_run(snakehead_openssl_update update, void *state, size_t words, const uint8_t *data, size_t size)
{
  /* (the largest context is SHA512_CTX's 216 bytes) */
  __attribute__((aligned(16))) uint8_t context[512];
  memset(context, 0, sizeof context);
  memcpy(context, state, words);
  (void)update(context, data, size);
  memcpy(state, context, words);
}

/* OpenSSL's function for the blocks at `data`, or null: `plain` is the C's, for one block */
static snakehead_openssl_update snakehead_openssl_for(snakehead_openssl_function *f, const char *name, size_t words, size_t block, size_t size,
                                                      void (*plain)(void *state, const uint8_t *data))
{
  if (__atomic_load_n(&f->known, __ATOMIC_ACQUIRE) != 0)
    return f->update;
  if (__atomic_add_fetch(&f->seen, size, __ATOMIC_RELAXED) < ((size_t)1 << 20))
    return NULL;
  snakehead_openssl_update update = NULL;
  void *library = dlopen("libcrypto.so.3", RTLD_NOW | RTLD_LOCAL);
  if (library == NULL)
    library = dlopen("libcrypto.so.1.1", RTLD_NOW | RTLD_LOCAL);
  if (library != NULL)
  {
    void *const symbol = dlsym(library, name);
    memcpy(&update, &symbol, sizeof update);
  }
  if (update != NULL)
  {
    __attribute__((aligned(16))) uint8_t data[256], ours[64], theirs[64];
    for (size_t i = 0; i < sizeof data; i++)
      data[i] = (uint8_t)(i * 37 + 11);
    for (size_t i = 0; i < sizeof ours; i++)
      ours[i] = theirs[i] = (uint8_t)(i * 91 + 5);
    snakehead_openssl_run(update, theirs, words, data, 2 * block);
    plain(ours, data);
    plain(ours, data + block);
    if (memcmp(ours, theirs, words) != 0)
      update = NULL;
  }
  f->update = update; /* (every thread finds the same) */
  __atomic_store_n(&f->known, 1, __ATOMIC_RELEASE);
  return update;
}

#define SNAKEHEAD_OPENSSL(NAME, WORDS, BLOCK, PLAIN, STATE, DATA, BLOCKS)                                                            \
  do                                                                                                                                 \
  {                                                                                                                                  \
    static snakehead_openssl_function function;                                                                                      \
    const size_t size = (size_t)(BLOCKS) * (BLOCK);                                                                                  \
    const snakehead_openssl_update update = size < 1024 ? NULL : snakehead_openssl_for(&function, NAME, WORDS, BLOCK, size, PLAIN); \
    if (update != NULL)                                                                                                              \
    {                                                                                                                                \
      snakehead_openssl_run(update, STATE, WORDS, DATA, size);                                                                       \
      return;                                                                                                                        \
    }                                                                                                                                \
  } while (0)

#else
#define SNAKEHEAD_OPENSSL(NAME, WORDS, BLOCK, PLAIN, STATE, DATA, BLOCKS)
#endif
#endif
