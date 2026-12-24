# error: 30:8: this call through Pr.go gives its default value of b, where C.go, which it may call, has another (CPython gives the object's class's): give the argument here, or write the same default value there
from typing import Protocol


class Pr(Protocol):
    def go(self, a: int, b: int = 5) -> int: ...


class A:
    def go(self, a: int, b: int = 5) -> int:
        return a - b


class C(A):
    def go(self, a: int, b: int = 7) -> int:
        return a - b


def run(p: Pr) -> int:
    return p.go(1)


def bound[T: Pr](p: T) -> int:
    return p.go(1)


ac: A = C()
print(run(ac), bound(ac), run(A()), run(C()))
xs: list[Pr] = [ac, A()]
print([x.go(1) for x in xs])
