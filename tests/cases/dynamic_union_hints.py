# snakehead: dynamic
# An untyped value where a hint is a union: taken as the member it is (a TypeError otherwise: tests/expect/dynamic/union_hint_wrong.py)
from typing import Any


class C:
    def __repr__(self):
        return "C()"


class D(C):
    def __repr__(self):
        return "D()"


class Holder:
    def __init__(self, k, v):
        self.items: list[Any] | None = v if k == 0 else None
        self.count: int | None = v if k == 1 else None
        self.size: float | None = v if k == 2 else None
        self.name: str | int = v if k == 3 else 0
        self.table: dict[str, Any] | list[Any] = v if k == 4 else []
        self.thing: C | str | None = v if k == 5 else None
        self.pair: tuple[Any, ...] | None = v if k == 6 else None
        self.raw: bytes | bool | None = v if k == 7 else None

    def held(self, k):
        return [self.items, self.count, self.size, self.name, self.table, self.thing, self.pair, self.raw][k]


def values(k):
    return [
        [None, [1, "x"], []], [None, 3, 2**70], [None, 1.5], ["s", 3], [{"k": 1}, [1]], [C(), D(), "s", None], [(1, 2), (), None], [b"b", True, None],
    ][k]


def item(h: list[Any] | None):
    return h


def number(x: int | str | None):
    return x


for k in range(8):
    for v in values(k):
        print(k, type(v).__name__, repr(Holder(k, v).held(k)))
for v in values(0):
    print(repr(item(v)))
for v in [None, 3, "s", 2**70]:
    print(repr(number(v)))
