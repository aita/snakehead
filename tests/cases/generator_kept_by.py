# ... held in a field, a cache, a list, a closure, or handed through a function, a property, a protocol, an overridden method
from collections.abc import Callable, Iterator
from functools import cache
from itertools import chain, islice
from typing import Protocol


@cache
def cached(n: int) -> Iterator[int]:
    return iter([n, n + 1, n + 2])


for x in cached(1):
    break
print(list(cached(1)))

def numbers() -> Iterator[int]:
    yield 1
    yield 2
    yield 3


class P:
    def __init__(self) -> None:
        self.g = numbers()

    @property
    def items(self) -> Iterator[int]:
        return self.g

    def __iter__(self) -> Iterator[int]:
        return self.g


class Source(Protocol):
    def source(self) -> Iterator[int]: ...


class Q:
    def __init__(self) -> None:
        self.g = numbers()

    def source(self) -> Iterator[int]:
        return self.g


def use(s: Source) -> None:
    for x in s.source():
        break


p = P()
for x in p.items:
    break
print(list(p.g))
p = P()
for x in p:
    break
print(list(p.g))
q = Q()
use(q)
print(list(q.g))


def same(g: Iterator[int]) -> Iterator[int]:
    return g


g = numbers()
for x in same(g):
    break
print(list(g))
g = numbers()
for x in chain(same(g), [9]):
    break
print(list(g))
g = numbers()
for x in islice(same(g), 2):
    break
print(list(g))
stack = [numbers()]
last = stack[0]
for x in stack.pop():
    break
print(list(last))


def captured() -> tuple[Iterator[int], Callable[[], int]]:
    g = numbers()

    def step() -> int:
        return next(g)

    return g, step


def both() -> Iterator[int]:
    g = numbers()

    def step() -> int:
        return next(g)

    steps.append(step)
    return g


steps: list[Callable[[], int]] = []
for x in both():
    break
print(steps[0]())


class Base:
    def items(self) -> Iterator[int]:
        return numbers()


class Holds(Base):
    def __init__(self) -> None:
        self.g = numbers()

    def items(self) -> Iterator[int]:
        return self.g


class Below(Holds):
    pass


h = Below()
b: Base = h
for x in b.items():
    break
print(list(h.g))
