"""Constants written with shifts and bit operators fold; shift edge cases.

`(1 << 32) - 1` is a constant (a mask the masked shift takes), `M: Final = (1 << 62) - 1`
compiles, ** with a constant exponent folds, -1 << 63 is INT64_MIN as CPython gives, and
LOW % -1 is 0. (1 << 63 does not fit in 64 bits, a compile-time error for a constant, so LOW
is written -(1 << 62) * 2.)
"""

from typing import Final

M: Final = (1 << 62) - 1
MASK32: Final = (1 << 32) - 1
HIGH: Final = 1 << 40
LOW: Final = -(1 << 62) * 2
FLAGS: Final = (1 | 4) ^ ~0 & 0xFF
P: Final = 2 ** 10
Q: Final = P >> 2


def hash32(x: int, n: int) -> int:
    return (x << n) & ((1 << 32) - 1)


def masked(x: int) -> int:
    return (x << 13) & M


def main() -> None:
    print(M, MASK32, HIGH, LOW, FLAGS)
    print(P, Q, 3 ** 5, (-2) ** 63, (-1) ** 99, 0 ** 0, 7 ** 1)
    print(~5, 5 ^ 3, 12 & 10, 12 | 3, -16 >> 2, 1 >> 70, -1 >> 70, 3 << 61)
    print(LOW % -1, 7 % -1, -1 << 63, LOW >> 63)
    print(hash32(0x12345678, 8), hash32(-1, 4), masked(-3), masked(1 << 50))
    a = -1
    print(a << 63, (a * 2) << 62, a >> 63)
    k = 0
    print(k << 100, 5 & HIGH, (5 << 38) & HIGH)


if __name__ == "__main__":
    main()
