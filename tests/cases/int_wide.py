"""Operations of machine ints whose result may leave 64 bits: done in 64 with an overflow test, and in ints of any size
from where one fails (snakehead::add64 and the others for one operation, snakehead::Wide for an expression of several)."""
from __future__ import annotations

from typing import Final

M63: Final = 0x7FFFFFFFFFFFFFFF
M40: Final = 0xFFFFFFFFFF


class Box:
    def __init__(self, n: int) -> None:
        self.n = n


def one(x: int, y: int) -> None:
    a = (x & M63) - (y & 1) * 5
    b = y & M63
    print(a + b, a - b, b - a, a * b, a + 1, -5 - b)


def several(x: int, y: int) -> None:
    a = x & M63
    b = -(y & M63)
    print(a * b + 1, a * a * a, a + b + a, a - b - b, b * b - a * a, (a + a) - (a + a), b - 1 - 1 - a)
    print(a * b // 7, a * b % 7, a * a // 8 + b, (a * b % M63) * a, a * b // 9223372036854775807, a * b // 1)
    print((a * 3 + b) * 2 // 6 - a, (a - b) % 1000, (b - a) % 1000, (a * b) % 4, (b - a) // 4)
    print(float(a * b + 1), (a * b + a) / 2, 1.0 / (a * a + b * b + 1))


def back(x: int) -> None:
    """Past 64 bits and inside them again, on the way."""
    a = x & M63
    print(a * 4 // 8 + a, a * a // (1 << 40) % 1000003, a + a - a - a + 7, (a + 1) * 2 - (a + 1) * 2)


def constants(x: int) -> None:
    """Constants on either side of 64 bits."""
    a = x & M63
    print((1 << 64) * a + 1, a * a - (1 << 63), a * a + ((1 << 63) - 1), a * -(1 << 63) - 1, (a - (1 << 64)) * a, a * a // (1 << 64),
          a * a % ((1 << 63) + 1), -(1 << 64) * (a + 1) + a)


def small(x: int, y: int) -> None:
    a = x & M40
    b = y & M40
    print(a * b, a * b + a, a * b * 2 - b, (a * b + 1) % 97, a * b * a // 3)


def held(x: int, box: Box) -> int:
    """Kept across calls and collections."""
    a = x & M63
    total = 0
    kept: list[int] = []
    for i in range(300):
        kept.append(a * a + i)
        box.n = a * i - a * a - i
        total += a * a * i + 1 if i % 3 else a * i * 2 // 5
    print(len(kept), kept[0], kept[299], box.n, sum(kept) % 1000000007)
    return total


def triangle(xs: list[float]) -> float:
    s = 0.0
    for i in range(len(xs)):
        for j in range(len(xs)):
            s += 1.0 / ((i + j) * (i + j + 1) // 2 + i + 1) * xs[j]
    return s


def huge(x: int) -> None:
    a = x & M63
    try:
        print(float(a * a * a * a * a * a * a * a * a * a * a * a * a * a * a * a * a * a))
    except OverflowError as e:
        print("OverflowError", e)


def main() -> None:
    values = [0, 1, 2, 3, 97, (1 << 31) - 1, 1 << 31, (1 << 32) + 1, 3037000499, 3037000500, 1 << 40, (1 << 61) + 3,
              (1 << 62) - 1, 1 << 62, (1 << 62) + 1, M63 - 1, M63, -1, -2, -(1 << 62), -(1 << 63), 1 << 70]
    for x in values:
        for y in values:
            one(x, y)
            several(x, y)
            small(x, y)
        back(x)
        constants(x)
        print(held(x, Box(x)))
        huge(x)
    print(triangle([1.0] * 40))


main()
