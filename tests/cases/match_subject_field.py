# SPDX-License-Identifier: MIT
"""A match statement on a field: what a case tells of it holds for the field read again in the arm,
as after isinstance(x.e, A)."""

from dataclasses import dataclass


@dataclass
class A:
    n: int


@dataclass
class B:
    s: str


@dataclass
class X:
    e: A | B
    o: A | None
    v: int | str


def h(a: A) -> int:
    return a.n


def f(x: X) -> int:
    match x.e:
        case A():
            return h(x.e)
        case B(s):
            return len(x.e.s) + len(s)


def g(x: X) -> int:
    match x.v:
        case int():
            return x.v + 1
        case _:
            return len(x.v)


def k(x: X) -> int:
    match x.o:
        case None:
            return 0
        case _:
            return x.o.n


def r(x: X, c: bool) -> int:
    match x.e:
        case A(n) if c:
            x.v = n
            return x.e.n + n
        case A():
            return -h(x.e)
        case B():
            print(x.e.s)
    return 9


a = X(A(3), None, 4)
b = X(B("xy"), A(6), "abc")
print(f(a), f(b), g(a), g(b), k(a), k(b), r(a, True), r(a, False), r(b, True))


def pair(x: X, y: X) -> int:
    match x.e, y.v:
        case A(), int():
            return x.e.n + y.v
        case A(), str():
            return len(y.v) + h(x.e)
        case B(), _:
            return len(x.e.s)
        case _:
            return 0


class Y:
    def __init__(self, x: X) -> None:
        self.x = x

    def go(self) -> int:
        match self.x.e:
            case A() if self.x.e.n > 100:
                return -1
            case A():
                self.x.e = B("changed")
                return len(self.x.e.s)
            case _:
                print(self.x.e.s)
                self.x = X(A(1), None, 1)
                return 0


print(pair(a, a), pair(a, b), pair(b, a))
print(Y(a).go(), Y(b).go())
