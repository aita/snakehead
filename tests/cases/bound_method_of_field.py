# SPDX-License-Identifier: MIT
# A method of an object in a field, an item or another object's field, as a value.
from __future__ import annotations

from collections.abc import Callable


class Inner:
    def __init__(self, limit: int) -> None:
        self.seen: dict[int, bool] = {}
        self.limit = limit

    def ask(self, n: int) -> bool:
        if n in self.seen:
            return False
        self.seen[n] = True
        return n > self.limit


class Quiet(Inner):
    def ask(self, n: int) -> bool:
        return not super().ask(n)


class Outer:
    def __init__(self, inner: Inner) -> None:
        self.inner = inner

    def count(self, xs: list[int]) -> int:
        ask = self.inner.ask
        return len([x for x in xs if ask(x)])

    def test(self) -> Callable[[int], bool]:
        return self.inner.ask


class Around:
    def __init__(self, outer: Outer) -> None:
        self.outer = outer


def main() -> None:
    for inner in (Inner(2), Quiet(2)):
        around = Around(Outer(inner))
        print(around.outer.count([1, 3, 4, 3]))
        ask = around.outer.inner.ask
        # the object is read when the value is made
        around.outer.inner = Inner(100)
        print(ask(9), around.outer.test()(9), around.outer.inner.ask(101))
    inners = [Inner(0), Quiet(0)]
    named = {"a": Inner(1)}
    of_item, of_value = inners[1].ask, named["a"].ask
    print(of_item(5), of_value(5), list(map(inners[0].ask, [0, 1, 1])))


main()
