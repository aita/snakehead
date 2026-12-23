# SPDX-License-Identifier: MIT
"""The random numbers of tests/model: a small generator of its own, so that CPython and Snakehead
draw the same ones, started again at each step from the seed and the step's number, so that a
step does the same whether or not the others are run (what the reducer of tests/model_test.py
needs)."""

import sys

MASK: int = 0xFFFFFFFF


class Rng:
    def __init__(self, seed: int, step: int) -> None:
        self.state: int = (seed * 2654435761 + step * 40503 + 12345) & MASK
        for _ in range(3):
            self.word()

    def word(self) -> int:
        x = self.state + 0x9E3779B9 & MASK
        self.state = x
        x = (x ^ (x >> 16)) * 0x21F0AAAD & MASK
        x = (x ^ (x >> 15)) * 0x735A2D97 & MASK
        return x ^ (x >> 15)

    def below(self, n: int) -> int:
        return self.word() % n

    def between(self, a: int, b: int) -> int:
        """a <= the result <= b"""
        return a + self.word() % (b - a + 1)

    def chance(self, percent: int) -> bool:
        return self.word() % 100 < percent


def ascii_of(s: str) -> str:
    """The text with what is not printable ASCII as numbers, on one line."""
    out: list[str] = []
    for ch in s:
        n = ord(ch)
        out.append(ch if 32 <= n < 127 and ch != "\\" else f"\\{n:x};")
    return "'" + "".join(out) + "'"


def steps() -> tuple[int, list[int]]:
    """The command line: SEED COUNT, or SEED - STEP... (only those steps)."""
    seed = int(sys.argv[1])
    if sys.argv[2] == "-":
        return seed, [int(a) for a in sys.argv[3:]]
    return seed, [n for n in range(int(sys.argv[2]))]
