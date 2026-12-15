# SPDX-License-Identifier: MIT
"""Generators dropped while suspended in a try/finally (SPEC.md 5.2 A8): CPython closes each one
when its last reference goes; the VM closes the ones a collection hands over at the next return,
and the rest at the program's end. Nothing is printed between the drops and the end, so the two
print the same: the finally blocks count, and the last one to run prints."""
from collections.abc import Iterator

N = 300
closed: list[int] = []
sizes: list[int] = []


def held(n: int) -> Iterator[list[int]]:
    data = [n] * 50   # some garbage per generator, so that a small arena collects meanwhile
    try:
        yield data
        yield data
    finally:
        closed.append(n)
        if len(closed) == N:
            print("all closed", sum(closed))


def raising(n: int) -> Iterator[int]:
    try:
        yield n
    finally:
        if n >= 0:
            raise ValueError("ignored while closing")


def use(n: int) -> int:
    g = held(n)
    first = next(g)
    return len(first)


def main() -> None:
    total = 0
    for i in range(N):
        total += use(i)
    r = raising(5)
    total += next(r)
    sizes.append(total)
    sizes.append(len(closed) // N)   # (0 or 1: when the closes ran is not printed)


if __name__ == "__main__":
    main()
