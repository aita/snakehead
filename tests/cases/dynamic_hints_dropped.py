# snakehead: dynamic
"""Hints that count as none: of a type that cannot be made here, and of one that the function itself contradicts."""
from collections.abc import Iterable
from dataclasses import dataclass, field
from typing import Optional


def half(xs: range) -> range:
    return xs[: len(xs) // 2]


def nothing_given(n) -> int:
    if n > 5:
        return n


def another() -> int:
    return "a str"


def rebound(n: int) -> str:
    text: int = "abc"
    text = text * n
    return text


@dataclass
class Row:
    name: str
    spans: range
    seen: Iterable[Optional[str]]
    notes: list = field(default_factory=list)


class Tray:
    def __init__(self, xs: list[int]) -> None:
        self.span: range = range(len(xs))
        self.xs = xs

    def any_big(self, xs: Iterable[Optional[int]]) -> bool:
        return any(x > 3 for x in xs if x)


def kept(x: float, n: int) -> float:
    return x


def gen(xs) -> Iterable[Optional[int]]:
    for x in xs:
        yield x or None


print(half(range(10)), nothing_given(3), nothing_given(7), another(), rebound(2))
r = Row("a", range(2), ["x", None])
r.notes.append(1)
print(r, r == Row("a", range(2), ["x", None], [1]))
t = Tray([1, 5])
print(t.span, t.any_big(t.xs), t.any_big([None, 1]), t.any_big(iter([4])))
print(kept(2.5, 1), list(gen([0, 1])), next(gen([7])))
