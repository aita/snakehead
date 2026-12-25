# SPDX-License-Identifier: MIT
# The operations of docs/design/integers.md 2.3 and the sources of 2.2, on ranges a function
# makes from its own constants and fixed-width values.
from enum import IntEnum
from typing import Literal

from snakehead.types import i8, u8, u64


class Level(IntEnum):
    LOW = 1
    HIGH = 40


def shifts(n: int, k: u8) -> int:
    a = n & 0xFF
    b = a << 3  # [0, 2040]
    c = a >> (k & 7)  # [0, 255]
    d = 1 << k  # k up to 255: 2**255 leaves 128 bits
    e = -a >> 2  # [-64, 0]
    return b + c + d + e


def divisions(n: int, m: i8) -> int:
    a = n % 1000  # [0, 999]
    q = a // int(m)  # m spans 0: both parts, [-999, 999]
    r = a % int(m)  # m of either sign: [-127, 126]
    s = (a + 1000) % 1000  # one constant, one run: [0, 999]
    t = -a // 7  # [-143, 0]
    return q + r + s + t


def powers(n: int) -> int:
    a = n % 10 - 5  # [-5, 4]
    p2 = a**2  # spans 0: [0, 25]
    p3 = a**3  # odd: [-125, 64]
    p0 = a**0  # [1, 1]
    pm = pow(n, 3, 7)  # as a % 7: [0, 6]
    px = a**a  # not a constant exponent: none
    return p2 + p3 + p0 + pm


def sources(xs: list[int], flag: bool, lv: Level, mode: Literal[2, 4, 8], big: u64) -> int:
    n = len(xs)  # [0, 2**60]
    t = flag + 1  # a bool as an int: [1, 2]
    v = Level.HIGH * 2  # an IntEnum member: [80, 80]
    w = lv * 2  # an IntEnum value that is not a member named: none
    x = mode * 3  # a Literal: [6, 24]
    y = int(big) + 1  # u64: [1, 2**64]: 128 bits
    z = abs(n - 100)  # [0, 2**60 - 100]
    return n + t + v + w + x + y + z


def words(b: bytes, i: int) -> int:
    # bytes of a slice read as an int, where all are there (else by a call, which has no range where signed)
    n = int.from_bytes(b[i:i + 2], "big") + int.from_bytes(b[:1], "little")  # [0, 65535] and [0, 255]
    n += int.from_bytes(b[i:i + 2], "little", signed=True)  # the read: [-32768, 32767]
    return n


def main() -> None:
    print(shifts(300, u8(3)), divisions(12345, i8(-7)), powers(17), sources([1, 2], True, Level.LOW, 4, u64(5)), words(bytes(range(200, 212)), 1))


main()
