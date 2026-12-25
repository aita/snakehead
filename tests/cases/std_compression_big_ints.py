# SPDX-License-Identifier: MIT
"""Limits and sizes past 64 bits given to lzma and compression.zstd: CPython's errors."""

import lzma
from compression import zstd


def one(k: int, n: int) -> None:
    packed = zstd.compress(b"abc" * 100)
    samples = [b"abc" * 100] * 20
    match k:
        case 0:
            lzma.LZMADecompressor(memlimit=n)
        case 1:
            print(len(lzma.LZMADecompressor().decompress(lzma.compress(b"abc"), n)))
        case 2:
            print(len(zstd.ZstdDecompressor().decompress(packed, n)))
        case 3:
            zstd.ZstdCompressor().set_pledged_input_size(n)
        case 4:
            zstd.train_dict(samples, n)
        case _:
            zstd.finalize_dict(zstd.ZstdDict(b"x" * 100, is_raw=True), samples, n, 1)


for k in range(6):
    for n in (10**30, -(10**30), 2**64, 2**64 - 2, 2**63 + 1 if k in (0, 3) else 2**63):
        try:
            one(k, n)
            print(k, "ok")
        except (ValueError, OverflowError) as e:
            print(k, type(e).__name__, e)
