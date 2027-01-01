# error: 14:15: expected T, got T | None
# SPDX-License-Identifier: MIT
# snakehead: dynamic
# A `T | None` given where a hint says T is an error when it is None, which it must not be where T itself stands for a type that holds None.
from typing import Callable


class Slots[T]:
    def __init__(self, n: int) -> None:
        self.items: list[T | None] = [None] * n

    def each(self, f: Callable[[T], None]) -> None:
        for i in range(len(self.items)):
            f(self.items[i])


def show(x: int | None) -> None:
    print(x)


a: Slots[int | None] = Slots(3)
a.each(show)
