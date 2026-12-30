# SPDX-License-Identifier: MIT
"""The digests of every length about the blocks, at once and in parts: the processor's instructions for SHA-1 and SHA-256
(runtime/native/hacl/snakehead_sha_x86.h) and the steps of the others (snakehead_blocks.h) give what CPython does."""

import hashlib

DATA = bytes([(i * i * 7 + i // 3) % 256 for i in range(5000)])


def all_of(name: str) -> str:
    total = hashlib.new(name)
    for n in range(300):
        total.update(hashlib.new(name, DATA[n : 2 * n]).digest())
    for n in (511, 512, 513, 1000, 4096, 4999, 5000):
        h = hashlib.new(name)
        for i in range(0, n, 77):
            h.update(DATA[i : min(i + 77, n)])
        assert h.digest() == hashlib.new(name, DATA[:n]).digest()
        total.update(h.digest())
    return total.hexdigest()


for name in ("sha1", "sha224", "sha256", "sha384", "sha512", "md5", "sha3_224", "sha3_256", "sha3_384", "sha3_512", "blake2b", "blake2s"):
    print(name, all_of(name))
print(hashlib.sha256(b"").hexdigest(), hashlib.sha1(b"").hexdigest(), hashlib.sha256(b"abc").hexdigest())
for size in (1, 135, 136, 137, 400):
    print(hashlib.shake_128(DATA[:size]).hexdigest(size)[-40:], hashlib.shake_256(DATA[: 3 * size]).hexdigest(size)[-40:])
# (after a megabyte the system's OpenSSL may do the blocks: the digests stay the same)
BIG = DATA * 13
for name in ("sha1", "sha256", "sha384", "sha512"):
    h = hashlib.new(name)
    for i in range(60):
        h.update(BIG[i:])
    print(name, h.hexdigest(), hashlib.new(name, BIG).hexdigest()[:20])
