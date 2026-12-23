"""Recursions deeper than 1000 after sys.setrecursionlimit(): a function, a match over a tree, the
==, hash and repr of a dataclass nested through its field, a generator. (WebAssembly and the
register VM hold no more than their default.)"""

import sys
from collections.abc import Iterator
from dataclasses import dataclass


@dataclass(frozen=True)
class Leaf:
    value: int


@dataclass(frozen=True)
class Sum:
    left: "Leaf | Sum"
    right: Leaf


def total(e: Leaf | Sum) -> int:
    match e:
        case Leaf(value=v):
            return v
        case Sum(left=a, right=b):
            return total(a) + total(b)


def nested(n: int) -> Leaf | Sum:
    e: Leaf | Sum = Leaf(0)
    for i in range(n):
        e = Sum(e, Leaf(i))
    return e


def count(n: int) -> Iterator[int]:
    if n > 0:
        yield n
        yield from count(n - 1)


def deep() -> None:
    e = nested(1050)
    print(total(e), e == nested(1050), e == nested(1049), {e: 1}[nested(1050)])
    print(len(repr(e)))
    print(sum(count(1050)))


def main() -> None:
    try:
        print(total(nested(1050)))
    except RecursionError:
        print("past the default")
    sys.setrecursionlimit(10000)
    try:
        deep()
    except RecursionError:
        print("past what this target holds")


if __name__ == "__main__":
    main()
