# SPDX-License-Identifier: MIT
"""Iterators given to a thread by way of a variable, a dict and another iterator: the functions they call run on that
thread, and the module variables these read are shared. A generator is refused there: its own thread resumes it."""

from collections.abc import Iterator
from threading import Thread

ADD: list[int] = [1, 2]
KEEP: list[int] = [1, 2, 3]
SCALE: list[int] = [1, 2, 3, 4]
OUT: list[int] = []


def add(x: int) -> int:
    return x + len(ADD)


def keep(x: int) -> bool:
    return x < len(KEEP)


def scale(x: int) -> int:
    return x * len(SCALE)


def total(it: Iterator[int]) -> None:
    OUT.append(sum(it))


def totals(its: dict[str, Iterator[int]]) -> None:
    for it in its.values():
        OUT.append(sum(it))


def pairs(it: Iterator[tuple[int, int]]) -> None:
    OUT.append(sum(a * b for a, b in it))


def main() -> None:
    mapped = map(add, [1, 2])
    kept: dict[str, Iterator[int]] = {}
    kept["a"] = filter(keep, [1, 2, 3, 4])
    numbered = enumerate(map(scale, [1, 2]))
    for t in [
        Thread(target=total, args=(mapped,)),
        Thread(target=totals, args=(kept,)),
        Thread(target=pairs, args=(numbered,)),
    ]:
        t.start()
        t.join()
    print(OUT, len(ADD), len(KEEP), len(SCALE))


main()
