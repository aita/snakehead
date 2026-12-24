# SPDX-License-Identifier: MIT
# op= of a container narrowed from an Optional, a union or an Any changes the object itself.
from typing import Any


class H:
    def __init__(self, s: set[int] | None, d: dict[str, int] | None, u: list[int] | int) -> None:
        self.s = s
        self.d = d
        self.u = u


def oset(y: set[int] | None) -> None:
    if y is not None:
        y |= {5}
        y -= {1}
        y ^= {9}
        y &= {5, 9, 2}
        print(sorted(y))


def odict(y: dict[str, int] | None) -> None:
    if y is not None:
        y |= {"z": 5}
        print(y)


def olist(y: list[int] | None) -> None:
    if y is not None:
        y += [7]
        y *= 2


def uni(y: list[int] | int) -> None:
    if isinstance(y, list):
        y += [8]
    else:
        y += 1
        print(y)


def field(h: H) -> None:
    if h.s is not None:
        h.s |= {7}
    if h.d is not None:
        h.d |= {"q": 1}
    if isinstance(h.u, list):
        h.u += [4]


def anys(x: Any) -> None:
    if isinstance(x, list):
        x += [1]
    elif isinstance(x, dict):
        more: dict[str, Any] = {"n": 2}
        x |= more


def rebound(y: set[int] | None) -> set[int] | None:
    if y is not None:
        y |= {1}
        y = y | {2}
        y |= {3}
    return y


def main() -> None:
    s = {1, 2}
    oset(s)
    print(sorted(s))
    d = {"a": 1}
    odict(d)
    print(d)
    xs = [1]
    olist(xs)
    uni(xs)
    uni(3)
    h = H(s, d, xs)
    field(h)
    ys: list[Any] = [xs[0]]
    anys(ys)
    ds: dict[str, Any] = {}
    anys(ds)
    print(xs, len(ys), len(ds), sorted(s), d)
    b = {0}
    c = rebound(b)
    print(0 if c is None else len(c), sorted(b))


main()
