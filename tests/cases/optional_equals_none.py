"""`x == None` and `x != None` of a value that may be None, on either side, are `is None` tests."""

# ruff: noqa: E711
import sys
from dataclasses import dataclass


class C:
    def __init__(self) -> None:
        self.n = 1


class Below(C):
    pass


@dataclass
class Data:
    n: int
    next: C | None = None


@dataclass(frozen=True)
class Value:
    n: int


def classes(d: Data | None, v: Value | None) -> None:
    print(d == None, None == d, d != None, None != d)
    print(v == None, None == v, v != None, None != v)
    if d is not None:
        print(d.next == None, None != d.next)


def side(c: C | None) -> C | None:
    print("side")
    return c


def f(
    c: C | None,
    i: int | None,
    s: str | None,
    x: list[int] | None,
    t: tuple[int, C | None] | None,
    g: float | None,
) -> None:
    print(c == None, None == c, c != None, None != c)
    print(i == None, None == i, i != None, None != i, g == None)
    print(s == None, None == s, s != None, None != s)
    print(x == None, None == x, x != None, None != x)
    print(t == None, None == t, t != None, None != t)
    print(sys.exception() == None, side(c) == None, None != side(c))


f(None, None, None, None, None, None)
f(C(), 0, "", [], (0, None), 0.0)
f(Below(), 1, "a", [1], (0, C()), 1.5)
classes(None, None)
classes(Data(1), Value(0))
classes(Data(1, Below()), Value(1))
