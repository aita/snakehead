# SPDX-License-Identifier: MIT
# A typed module's value classes: NamedTuples and frozen dataclasses of numbers, one within another
from dataclasses import dataclass
from typing import Any, NamedTuple

from snakehead.types import narrow


class Pt(NamedTuple):
    x: int
    y: int = 0

    def norm(self) -> int:
        return self.x * self.x + self.y * self.y

    def add(self, o: "Pt") -> "Pt":
        return Pt(self.x + o.x, self.y + o.y)


@dataclass(frozen=True)
class Span:
    lo: int
    hi: int
    on: bool = True

    def size(self) -> int:
        return self.hi - self.lo

    @property
    def mid(self) -> float:
        return (self.lo + self.hi) / 2


@dataclass(frozen=True, order=True)
class Deep:
    s: Span
    p: Pt
    f: float


def pt(x: int) -> Pt:
    return Pt(x)


def pts() -> list[Pt]:
    return [Pt(1), Pt(2, 3)]


def deep(n: int) -> Deep:
    return Deep(Span(0, n), Pt(n, 2**80), 0.5)


def maybe(n: int) -> Span | None:
    return Span(n, n + 1) if n > 0 else None


def total(ps: list[Pt], one: Pt, sp: Span | None = None) -> int:
    return sum(p.x for p in ps) + one.y + (sp.hi if sp is not None else 0)


def either(v: Pt | int) -> str:
    return "int" if isinstance(v, int) else f"pt{v.x}"


def held() -> list[str]:
    a: Any = Pt(3, 4)
    xs: list[Any] = [a, Span(1, 5), 3, deep(2)]
    out: list[str] = []
    for v in xs:
        if isinstance(v, Pt):
            out.append(f"{v.x} {v.norm()} {v}")
        elif isinstance(v, Span):
            out.append(f"{v.size()} {v}")
        elif isinstance(v, Deep):
            out.append(f"{v.p.y}")
        else:
            out.append("?")
    out.append(str(narrow(Pt, a).add(Pt(1))))
    try:
        narrow(Span, a)
    except TypeError as e:
        out.append(str(e))
    return out
