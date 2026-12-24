"""Calls through a Protocol whose class, or one below it, has another default value or other names: where every
argument is given, by position, they are those of the call."""
from typing import Protocol


class Pr(Protocol):
    def go(self, a: int, b: int = 5) -> int: ...
    def named(self, a: int, b: int = 1, *, c: int = 2) -> int: ...


class A:
    def go(self, x: int, y: int = 5) -> int:
        return x - y

    def named(self, a: int, b: int = 1, *, c: int = 2) -> int:
        return a + 10 * b + 100 * c


class C(A):
    def go(self, x: int, y: int = 7) -> int:
        return x - 2 * y


def run(p: Pr) -> int:
    return p.go(1, 2) + p.named(b=3, a=1) + p.named(1, c=4)


def bound[T: Pr](p: T) -> int:
    return p.go(1, 5)


ac: A = C()
xs: list[Pr] = [ac, A()]
print(run(ac), run(A()), bound(ac), bound(A()), [x.go(3, 1) for x in xs], ac.go(1), A().go(1))
