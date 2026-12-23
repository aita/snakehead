# SPDX-License-Identifier: MIT
"""xs + [x] and xs += [x]: a display beside a list is a list of its type, a union, an optional, a
tuple with None; an empty display and a choice between two."""
from dataclasses import dataclass


@dataclass(frozen=True)
class A:
    x: int


@dataclass(frozen=True)
class B:
    y: str


def f(xs: list[A | B]) -> list[A | B]:
    return xs + [A(1)]


def g(xs: list[A | B]) -> list[A | B]:
    return [B("0")] + xs + [A(1), B("2")]


xs: list[A | B] = [A(0)]
print(f(xs), g(xs))
xs += [B("z")]
xs.extend([A(4)])
ys: list[int | None] = [1]
print(xs, ys + [None], [None] + ys)
n = 3
print([1, 2] + [n], ys + ([None] if n > 2 else []), xs + [] == xs, g([]) + [A(7)])


class H:
    def __init__(self) -> None:
        self.xs: list[A | B] = []


h = H()
h.xs += [A(1)]
h.xs = [B("q")] + h.xs
d: dict[str, list[A | B]] = {"k": []}
d["k"] += [B("v")]
zs: list[tuple[str, int | None]] = []
zs += [("a", None)]
zs = zs + [("b", 1)]
fl: list[float] = [1.5] + [2.5]
print(h.xs, d, zs, fl)
