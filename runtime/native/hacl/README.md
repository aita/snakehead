# HACL\*

The hash functions of [HACL\*](https://github.com/hacl-star/hacl-star) (MD5, SHA-1, SHA-2, SHA-3, BLAKE2), as
CPython 3.14.6 carries them in `Modules/_hacl`: revision `8ba599b2f6c9701b3dc961db895b0856a2210f76`. The files are
CPython's copies, but for the lines that name `snakehead_` (an `#include` and its `#define`, and an `if` at the top of the
functions that do the blocks), which are written again after a new version is copied from there. They ask three headers of
Snakehead's:

- `snakehead_sha_x86.h`: whether the processor's own SHA instructions did the blocks, in `sha256_update`,
  `Hacl_Hash_SHA2_sha256_update_nblocks` and `Hacl_Hash_SHA1_update_multi` (five times as fast).
- `snakehead_blocks.h`: the steps of MD5, SHA-512 and SHA-3 written out, in `Hacl_Hash_MD5_update_multi`, `sha512_update`,
  `Hacl_Hash_SHA2_sha512_update_nblocks` and `absorb_inner_32` (1.2 to 1.8 times as fast).

- `snakehead_openssl.h`: on Linux (x86-64, ARM64) the blocks of SHA-1, SHA-256 and SHA-512 by the running system's OpenSSL, if it has one, once a
  megabyte was hashed; not where the processor's SHA instructions do them. Nothing is linked.

HACL\*'s HMAC and the SIMD versions of BLAKE2 are left out. MIT License, at the top of each file.

`snakehead build` compiles them into a program that imports `hashlib` or `hmac`
([docs/design/native-libs.md](../../../docs/design/native-libs.md)); `runtime/native/hashlib.cpp` calls them.
