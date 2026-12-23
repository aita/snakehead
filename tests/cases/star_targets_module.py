"""Starred targets at a module's top, in a generator, a closure, of *args and in a generic function."""

from collections.abc import Iterator
from typing import NamedTuple

first, *rest = [1, 2, 3]
print(first, rest)
*lead, tail = "a", "b", "c"
print(lead, tail)
for a, *b in [[1, 2], [3]]:
    print(a, b)
xs, i = [0, 1, 2], 0
i, *xs[1:] = [7, 8, 9]
print(xs, i)


def g(xs: list[list[int]]) -> Iterator[int]:
    for a, *b in xs:
        yield a
        yield sum(b)
    c, *d = xs
    yield len(d)
    for x in list(range(2)):
        yield x


def outer(xs: list[int]) -> int:
    n, *more = xs

    def inner() -> int:
        return n + len(more)

    return inner()


def summed(*args: int) -> int:
    if not args:
        return 0
    x, *others = args
    return x + summed(*others)


print(list(g([[1, 2], [3]])), outer([5, 6, 7]), summed(1, 2, 3), rest)


def same[T](xs: list[T]) -> list[T]:
    head, *t = xs
    return t


print(same([1, 2]), same(["a", "b"]))


def rebound() -> int:
    global first, rest
    n = len(rest)
    first, *rest = [n, 7, 8, 9]
    return n


def shared() -> list[int]:
    a, *rest = [5, 6]

    def read() -> list[int]:
        return rest

    a, *rest = [6, 7]
    return read()


print(rebound(), first, rest, shared(), rest)
