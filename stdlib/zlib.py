# SPDX-License-Identifier: MIT AND PSF-2.0
"""zlib's checksums: crc32() and adler32().

Snakehead: the checksums alone, of bytes and bytearray; no compression.

The functions' docstrings are CPython 3.14's.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
"""

import binascii

__all__ = ["adler32", "crc32"]

_BASE = 65521  # the largest prime smaller than 65536


def crc32(data: bytes | bytearray, value: int = 0, /) -> int:
    """Compute a CRC-32 checksum of data."""
    return binascii.crc32(bytes(data) if isinstance(data, bytearray) else data, value)


def adler32(data: bytes | bytearray, value: int = 1, /) -> int:
    """Compute an Adler-32 checksum of data."""
    a = value & 0xFFFF
    b = (value >> 16) & 0xFFFF
    buf = bytes(data) if isinstance(data, bytearray) else data
    n = len(buf)
    at = 0
    while at < n:
        # the sums stay small over this many bytes, so the remainder is taken once
        end = min(at + 5552, n)
        for i in range(at, end):
            a += buf[i]
            b += a
        a %= _BASE
        b %= _BASE
        at = end
    return b << 16 | a
