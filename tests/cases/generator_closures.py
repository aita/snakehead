"""Closures sharing a generator's variables: a nested function assigning one with nonlocal
between yields, a lambda reading one the generator changes later (both read its cell, as
CPython reads the variable when they run), and a closure kept after the generator finished."""
from collections.abc import Callable, Iterator


def counter(n: int) -> Iterator[int]:
    total = 0

    def add(k: int) -> None:
        nonlocal total
        total += k

    for i in range(n):
        add(i)
        yield total


def watcher() -> Iterator[Callable[[], int]]:
    seen = 1
    peek: Callable[[], int] = lambda: seen * 10
    yield peek
    seen = 2
    yield peek
    seen = 3


def main() -> None:
    for t in counter(4):
        print("total", t)
    peeks: list[Callable[[], int]] = []
    for p in watcher():
        print("peek now", p())
        peeks.append(p)
    for p in peeks:
        print("peek after", p())


if __name__ == "__main__":
    main()
