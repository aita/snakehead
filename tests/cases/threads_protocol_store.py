# SPDX-License-Identifier: MIT
"""A thread assigns a field of a shared object through a Protocol: what it stored outlives the thread."""
import gc
from threading import Thread
from typing import Protocol


class Named(Protocol):
    unit: str
    parts: list[int]


class Bag:
    def __init__(self, n: int) -> None:
        self.unit = f"bag {n}"
        self.parts = [n]


class Rope:
    def __init__(self, n: int) -> None:
        self.pad = n
        self.parts = [n, n]
        self.unit = f"rope {n}"


bags = [Bag(i) for i in range(5)]
ropes = [Rope(i) for i in range(5)]


def rename(xs: list[Named], turn: int) -> None:
    for i, x in enumerate(xs):
        x.unit = f"{x.unit} turn {turn}"
        x.parts = [turn, i]


def work(turn: int) -> None:
    named: list[Named] = [*bags, *ropes]
    rename(named, turn)


def main() -> None:
    for turn in range(3):
        t = Thread(target=work, args=(turn,))
        t.start()
        t.join()
        gc.collect()
        junk = [[f"junk {i} {j}" for j in range(3)] for i in range(500)]
        print(len(junk), [b.unit for b in bags], [r.parts for r in ropes])


if __name__ == "__main__":
    main()
