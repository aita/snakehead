# snakehead: mode=python
# SPDX-License-Identifier: MIT
# int-size: 64
"""Offsets and sizes that the standard modules compare with what a C integer holds, known as the program runs."""
import bz2
import hashlib
import lzma
import struct
import zlib


def read(data, k):
    return struct.unpack_from("<I", data, 16 * k)


def main():
    data = bytes(range(32))
    print(read(data, 0), read(data, 1), read(data, -1))
    for k in (2, -3):
        try:
            print(read(data, k))
        except struct.error as e:
            print(e)
    b = bytearray(8)
    for k in range(-1, 2):
        struct.pack_into("<H", b, 4 * k, 513 + k)
    print(b)
    for offset in (0, 3, 2**48 - 1, 2**48, 2**62):
        print(hashlib.blake2b(b"a", digest_size=8, node_offset=offset).hexdigest())
        try:
            print(hashlib.blake2s(b"a", digest_size=8, node_offset=offset).hexdigest())
        except OverflowError as e:
            print(e)
    for most in (2, -1):
        print(zlib.decompressobj().decompress(zlib.compress(b"abc"), abs(most)), bz2.BZ2Decompressor().decompress(bz2.compress(b"abc"), most),
              lzma.LZMADecompressor().decompress(lzma.compress(b"abc"), most))


main()
