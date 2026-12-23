"""Decorated methods of generic classes, dataclasses, enums and overriding ones; a traceback of one."""

from collections.abc import Callable
from dataclasses import dataclass
from enum import Enum
from typing import Protocol


def chk[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    def wrapper(*args: P.args, **kwargs: P.kwargs) -> R:
        print(f.__name__)
        return f(*args, **kwargs)

    return wrapper


class Box[T]:
    def __init__(self, x: T) -> None:
        self.x = x

    @chk
    def get(self) -> T:
        return self.x

    @chk
    def put(self, x: T) -> None:
        self.x = x

    @property
    @chk
    def val(self) -> T:
        return self.x


def swap(f: Callable[["P2", "P2"], int]) -> Callable[["P2", "P2"], int]:
    def inner(a: "P2", b: "P2") -> int:
        if a.x > b.x:
            return f(b, a)
        return f(a, b)

    return inner


@dataclass
class P2:
    x: int

    @swap
    def dist(self, o: "P2") -> int:
        return o.x - self.x

    @chk
    def plus(self, o: "P2") -> "P2":
        return P2(self.x + o.x)

    @chk
    def __eq__(self, o: object) -> bool:
        return isinstance(o, P2) and o.x == self.x

    @chk
    def size(self) -> int:
        return self.x


class HasDist(Protocol):
    def dist(self, o: P2, /) -> int: ...


class E(Enum):
    A = 1
    B = 2

    @chk
    def twice(self) -> int:
        return self.value * 2


class Base:
    @chk
    def go(self, x: int) -> int:
        return x

    def run(self) -> int:
        return self.go(3)


class Kid(Base):
    def go(self, x: int) -> int:
        return super().go(x) + 1


class Grand(Kid):
    @chk
    def go(self, x: int) -> int:
        return super().go(x) + 1

    @chk
    def fail(self) -> int:
        raise ValueError(self.go(1))


def main() -> None:
    b = Box(3)
    b.put(4)
    print(b.get(), b.val, Box("s").get())
    p, q = P2(1), P2(5)
    print(p.dist(q), q.dist(p), p.plus(q).x, p == q)
    h: HasDist = p
    print(h.dist(q))
    print(E.A.twice(), E.B.twice())
    for x in [Base(), Kid(), Grand()]:
        print(x.run())
    g = Grand().go
    print(g(7), list(map(Base().go, [1, 2])))
    Grand().fail()


main()
