# SPDX-License-Identifier: MIT
"""sha1() and sha256() of every length about their blocks, at once and in parts: the processor's instructions
for them (runtime/native/hacl/snakehead_sha_x86.h) give what the C does."""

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


for name in ("sha1", "sha224", "sha256", "sha384", "sha512", "md5"):
    print(name, all_of(name))
print(hashlib.sha256(b"").hexdigest(), hashlib.sha1(b"").hexdigest(), hashlib.sha256(b"abc").hexdigest())
