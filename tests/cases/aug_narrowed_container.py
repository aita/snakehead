# SPDX-License-Identifier: MIT
# op= of a container narrowed from an Optional, a union or an Any changes the object itself.
from typing import Any


class H:
    def __init__(self, b: bytearray | None, s: set[int] | None, d: dict[str, int] | None, u: bytearray | int) -> None:
        self.b = b
        self.s = s
        self.d = d
        self.u = u


def opt(y: bytearray | None) -> None:
    if y is not None:
        y += b"n"
        y *= 2
        print(y)


def uni(y: bytearray | int) -> None:
    if isinstance(y, bytearray):
        y += b"n"
        y *= 2
        print(y)
    else:
        y += 1
        print(y)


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


def field(h: H) -> None:
    if h.b is not None:
        h.b += b"f"
        h.b *= 2
    if h.s is not None:
        h.s |= {7}
    if h.d is not None:
        h.d |= {"q": 1}
    if isinstance(h.u, bytearray):
        h.u += b"u"


def olist(y: list[int] | None) -> None:
    if y is not None:
        y += [7]
        y *= 2


def anys(x: Any) -> None:
    if isinstance(x, list):
        x += [1]
    elif isinstance(x, dict):
        more: dict[str, Any] = {"n": 2}
        x |= more
    elif isinstance(x, bytearray):
        x += b"n"


def rebound(y: bytearray | None) -> bytearray | None:
    if y is not None:
        y += b"1"
        y = y + b"2"
        y += b"3"
    return y


def main() -> None:
    x = bytearray(b"m")
    opt(x)
    print(x)
    uni(x)
    uni(3)
    print(x)
    s = {1, 2}
    oset(s)
    print(sorted(s))
    d = {"a": 1}
    odict(d)
    print(d)
    h = H(x, s, d, x)
    field(h)
    xs = [1]
    olist(xs)
    ys: list[Any] = [xs[0]]
    anys(ys)
    ds: dict[str, Any] = {}
    anys(ds)
    bs = bytearray(b"m")
    anys(bs)
    print(xs, len(ys), len(ds), bs)
    b = bytearray(b"0")
    print(rebound(b), b)
    print(x, sorted(s), d)


main()
