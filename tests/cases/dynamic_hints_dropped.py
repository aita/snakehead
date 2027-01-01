# snakehead: mode=python
"""Hints that count as none: of a type that cannot be made here."""
from collections.abc import Iterable
from dataclasses import dataclass, field
from typing import Optional


def half(xs: range) -> range:
    return xs[: len(xs) // 2]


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


def grouped(xs):
    out: list[list[bytes]] = [[bytes([x])] for x in xs]
    while len(out) > 2:
        more = []
        for ys in out[1:]:
            more.append(ys + [xs[0]])
        out = more
    return out


print(grouped([1, 2]), grouped([1, 2, 3, 4]))
print(half(range(10)))
r = Row("a", range(2), ["x", None])
r.notes.append(1)
print(r, r == Row("a", range(2), ["x", None], [1]))
t = Tray([1, 5])
print(t.span, t.any_big(t.xs), t.any_big([None, 1]), t.any_big(iter([4])))
print(kept(2.5, 1), list(gen([0, 1])), next(gen([7])))


# A parameter that is hinted again keeps the argument
def again(y, *rest, k=2):
    y: range
    rest: range
    k: range
    return y, rest, k


print(again(5), again(6, 7, k=8))
