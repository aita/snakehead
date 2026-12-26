# SPDX-License-Identifier: MIT
"""A frozen object whose field is assigned through a Protocol keeps what it was given."""
import gc
from typing import Protocol


class Named(Protocol):
    unit: str
    parts: list[int]

    def size(self) -> int: ...


class Bag:
    def __init__(self, n: int) -> None:
        self.unit = f"bag {n}"
        self.parts = [n]

    def size(self) -> int:
        return len(self.parts)


class Rope:
    def __init__(self, n: int) -> None:
        self.pad = n
        self.parts = [n, n]
        self.unit = f"rope {n}"

    def size(self) -> int:
        return self.pad + len(self.parts)


def rename(xs: list[Named], turn: int) -> None:
    for i, x in enumerate(xs):
        x.unit += f" turn {turn}"
        x.parts = [turn, i, x.size()]


def churn() -> int:
    gc.collect()
    junk = [[f"junk {i} {j}" for j in range(3)] for i in range(500)]
    return len(junk)


def main() -> None:
    bags, ropes = [Bag(i) for i in range(5)], [Rope(i) for i in range(5)]
    named: list[Named] = [*bags, *ropes]
    gc.freeze()
    for turn in range(3):
        rename(named, turn)
        churn()
    print([b.unit for b in bags], [b.parts for b in bags])
    print([r.unit for r in ropes], [r.parts for r in ropes])
    gc.unfreeze()
    churn()
    print(bags[0].unit, ropes[4].unit, ropes[4].parts)


main()
