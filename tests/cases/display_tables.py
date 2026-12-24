# SPDX-License-Identifier: MIT
"""Displays of eight literals and more, which the C++ makes from constant tables: the order, equal keys,
the types of a row, and what stays an ordinary display."""

from snakehead.types import i32, u8, u64

CODES = {
    "Aacute": 193,
    "a": 1,
    "": 0,
    "é": 233,
    "tab\t": 9,
    'quote"': 34,
    "back\\": 92,
    "日本": 2,
    "a": 7,
    "long" * 1 + "x": 3,
}
WIDE: list[int] = [0, 1, -1, 2**31 - 1, 2**31, -(2**31), 2**62, 2**63 - 1, -(2**63)]
BIG: list[int] = [1, 2, 3, 4, 5, 6, 7, 8, 2**64, -(2**70)]
RATIOS = [0.5, -0.0, 1e300, float(3), -2.5, 1e-7, 3.0, 100000.0]
MIXED: list[float] = [1, 2.5, -3, 4, 5, 6, 7, 8]
LIMITS = [float("inf"), float("-inf"), float("nan"), 0.0, 1.0, 2.0, 3.0, 4.0]
FLAGS = [True, False, True, True, False, False, True, False]
NUL = ["a\0b", "c", "d", "e", "f", "g", "h", "i"]


def points() -> list[tuple[int, str, tuple[float, bool]]]:
    return [
        (1, "one", (1.5, True)),
        (2, "two", (2.5, False)),
        (3, "three", (3.5, True)),
        (4, "four", (4.5, False)),
        (2**40, "far", (5.5, True)),
        (6, "six", (6.5, False)),
        (7, "seven", (7.5, True)),
        (8, 'a, {b} "c"', (8.5, False)),
    ]


def grid() -> dict[tuple[int, int], str]:
    return {
        (0, 0): "a",
        (0, 1): "b",
        (1, 0): "c",
        (1, 1): "d",
        (0, 0): "e",
        (2, 0): "f",
        (2, 1): "g",
        (2, 2): "h",
    }


def fixed() -> tuple[list[i32], list[u8], list[u64]]:
    return (
        [i32(1), i32(-2), i32(3), i32(4), i32(5), i32(6), i32(7), i32(2**31)],
        [u8(1), u8(255), u8(256), u8(-1), u8(5), u8(6), u8(7), u8(8)],
        [u64(1), u64(-1), u64(3), u64(4), u64(5), u64(6), u64(7), u64(2**63)],
    )


class Table:
    def __init__(self) -> None:
        self.primes = [2, 3, 5, 7, 11, 13, 17, 19]
        self.names = {"x": 1, "y": 2, "z": 3, "u": 4, "v": 5, "w": 6, "s": 7, "t": 8}


def noisy(n: int) -> int:
    print("noisy", n)
    return n


def total(xs: list[int], start: int) -> int:
    return sum(xs) + start


def rows_of_words() -> list[list[str]]:
    return [
        ["a", "b", "c", "d", "e", "f", "g", "h"],
        ["x"],
        ["1", "2", "3", "4", "5", "6", "7", "8", "9"],
    ]


def main() -> None:
    print(CODES, len(CODES))
    print(WIDE, BIG)
    print(RATIOS, [x / 2 for x in MIXED], FLAGS)
    print(LIMITS)
    print([len(s) for s in NUL])
    print(points())
    print(grid(), list(grid())[0])
    print(fixed())
    a, b = Table(), Table()
    a.primes.append(23)
    a.names["x"] = 0
    print(a.primes, b.primes, a.names["x"], b.names["x"])
    # a new container each time it is evaluated
    seen: list[list[int]] = []
    for i in range(3):
        row = [1, 2, 3, 4, 5, 6, 7, 8]
        row[i] = 0
        seen.append(row)
    print(seen)
    # beside operands with effects
    print(total([1, 2, 3, 4, 5, 6, 7, 8], noisy(5)), [noisy(1), 2, 3, 4, 5, 6, 7, 8])
    print(
        5 in {1, 2, 3, 4, 5, 6, 7, 8},
        sorted({"b", "a", "c", "d", "e", "f", "g", "h", "a"}),
    )
    print(
        {8, 1, 16, 24, 3, 32, 40, 2, 9}, {1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 1.0}
    )
    for n, name in [
        (1, "a"),
        (2, "b"),
        (3, "c"),
        (4, "d"),
        (5, "e"),
        (6, "f"),
        (7, "g"),
        (8, "h"),
    ]:
        if n % 3 == 0:
            print(n, name)
    print({"a": 1, "b": 2, "c": 3, "d": 4, "e": 5, "f": 6, "g": 7, "h": 8}["d"])
    print(rows_of_words())
    try:
        raise ValueError([1, 2, 3, 4, 5, 6, 7, 8])
    except ValueError as e:
        print(e)
    try:
        print([1, 2, 3, 4, 5, 6, 7, 8][noisy(9)])
    except IndexError as e:
        print(e)


if __name__ == "__main__":
    main()
