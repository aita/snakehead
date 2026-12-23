# SPDX-License-Identifier: MIT
"""MD5 (RFC 1321), for the function digests: the subset has no hashlib."""

from __future__ import annotations

import math
from typing import Final

SHIFTS: Final[list[int]] = [7, 12, 17, 22, 5, 9, 14, 20, 4, 11, 16, 23, 6, 10, 15, 21]
SINES: Final[list[int]] = [math.floor(abs(math.sin(float(i + 1))) * 4294967296.0) for i in range(64)]


def word_hex(w: int) -> str:
    return "".join([f"{(w >> shift) & 0xFF:02x}" for shift in (0, 8, 16, 24)])


def md5_hex(message: bytes) -> str:
    size = len(message)
    data = bytearray(message)
    data.append(0x80)
    while len(data) % 64 != 56:
        data.append(0)
    for i in range(8):
        data.append((size * 8 >> (8 * i)) & 0xFF)
    a0 = 0x67452301
    b0 = 0xEFCDAB89
    c0 = 0x98BADCFE
    d0 = 0x10325476
    for start in range(0, len(data), 64):
        words: list[int] = []
        for i in range(start, start + 64, 4):
            words.append(data[i] | data[i + 1] << 8 | data[i + 2] << 16 | data[i + 3] << 24)
        a = a0
        b = b0
        c = c0
        d = d0
        for i in range(64):
            turn = i // 16
            if turn == 0:
                f = (b & c) | (~b & d)
                g = i
            elif turn == 1:
                f = (d & b) | (~d & c)
                g = (5 * i + 1) % 16
            elif turn == 2:
                f = b ^ c ^ d
                g = (3 * i + 5) % 16
            else:
                f = c ^ (b | (~d & 0xFFFFFFFF))
                g = (7 * i) % 16
            f = (f + a + SINES[i] + words[g]) & 0xFFFFFFFF
            a = d
            d = c
            c = b
            # (& 31: an element of a list has no range, and the shifts below then no machine integer)
            shift = SHIFTS[turn * 4 + i % 4] & 31
            b = (b + ((f << shift) | (f >> (32 - shift)))) & 0xFFFFFFFF
        a0 = (a0 + a) & 0xFFFFFFFF
        b0 = (b0 + b) & 0xFFFFFFFF
        c0 = (c0 + c) & 0xFFFFFFFF
        d0 = (d0 + d) & 0xFFFFFFFF
    return word_hex(a0) + word_hex(b0) + word_hex(c0) + word_hex(d0)
