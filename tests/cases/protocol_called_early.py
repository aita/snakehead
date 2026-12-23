# Methods of classes before and after a Protocol call functions with a parameter of it, which are
# defined after all of them.
from collections.abc import Callable
from typing import Protocol


class Bag:
    def __init__(self, items: list[int]) -> None:
        self.items = items

    def size(self) -> int:
        return len(self.items)

    def twice(self) -> int:
        return measure(self) * 2

    def name(self) -> str:
        return "bag"


class Named(Protocol):
    def name(self) -> str: ...


class Before:
    def go(self) -> str:
        return both(Bag([1, 2]), Bag([3]))


class Sized2(Protocol):
    def size(self) -> int: ...


class After:
    def go(self) -> int:
        return measure(Bag([1]))

    @property
    def held(self) -> int:
        f: Callable[[], int] = lambda: measure(Bag([1, 2, 3]))
        return f()


def early() -> str:
    return both(Bag([]), Bag([7, 7]))


def measure(extra: Sized2) -> int:
    return extra.size()


def both(a: Named, b: Sized2) -> str:
    return f"{a.name()} {b.size()}"


print(After().go(), After().held, Bag([1, 2]).twice(), Before().go(), early())
