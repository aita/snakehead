# HACL\*

The hash functions of [HACL\*](https://github.com/hacl-star/hacl-star) (MD5, SHA-1, SHA-2, SHA-3, BLAKE2), as
CPython 3.14.6 carries them in `Modules/_hacl`: revision `8ba599b2f6c9701b3dc961db895b0856a2210f76`. The files are
CPython's copies, unchanged: a new version is copied from there. HACL\*'s HMAC and the SIMD versions of BLAKE2 are
left out. MIT License, at the top of each file.

`snakehead build` compiles them into a program that imports `hashlib` or `hmac`
([docs/design/native-libs.md](../../../docs/design/native-libs.md)); `runtime/native/hashlib.cpp` calls them.
