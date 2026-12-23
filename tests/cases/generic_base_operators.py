"""Special methods a class inherits from an instance of a generic class: in the base's type
arguments, and one that gives Self as an object of the class."""

from collections.abc import Iterator
from typing import Self


class Bag[T]:
    made = 0

    def __init__(self, xs: list[T]) -> None:
        self.xs = xs
        Bag.made += 1

    def __len__(self) -> int:
        return len(self.xs)

    def __iter__(self) -> Iterator[T]:
        return iter(self.xs)

    def __getitem__(self, i: int) -> T:
        return self.xs[i]

    def __contains__(self, x: object) -> bool:
        return len(self.xs) > 2

    def __add__(self, o: "Bag[T]") -> "Bag[T]":
        return Bag(self.xs + o.xs)

    def __iadd__(self, o: "Bag[T]") -> Self:
        self.xs = self.xs + o.xs
        return self


class Ints(Bag[int]):
    default: int | None = None

    def total(self) -> int:
        return sum([x for x in self]) + (
            self.default if self.default is not None else 0
        )


a = Ints([1, 2])
a += Ints([5])
a.default = 10
print(
    len(a),
    a[0],
    3 in a,
    [x for x in a],
    a.total(),
    len(a + a),
    bool(Ints([])),
    Bag.made,
)
b = a
b += a
b.default = None
print(b.total(), a.total(), b is a)
