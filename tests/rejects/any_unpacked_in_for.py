# error: 8:9: an Any value must be narrowed before unpacking it: test isinstance(x, T) first
from collections.abc import Iterator
from typing import Any


def f(rows: Iterator[Any]) -> int:
    n = 0
    for (a, b) in rows:
        n += 1
    return n


if __name__ == "__main__":
    xs: list[Any] = []
    print(f(iter(xs)))
