# `T | None` of a type parameter where T holds None itself (an optional, Any): its None is the None of `T | None`.
from collections.abc import Iterator
from typing import Any


class C:
    def __init__(self, n: int) -> None:
        self.n = n


def f[T](x: T) -> bool:
    o: T | None = x
    return o is None


def g[T](x: T) -> bool:
    o: T | None = None
    o = x
    if o is None:
        return True
    return False


def h[T](xs: list[T]) -> int:
    n = 0
    for x in xs:
        o: T | None = x
        if o is not None:
            n += 1
    return n


class Cell[T]:
    def __init__(self) -> None:
        self.v: T | None = None

    def put(self, x: T) -> bool:
        self.v = x
        return self.v is None

    def get(self) -> T:
        assert self.v is not None
        return self.v

    def swap(self, x: T) -> T | None:
        old, self.v = self.v, x
        return old

    def get_or(self, d: T) -> T:
        return self.v if self.v is not None else d

    def walrus(self) -> int:
        if (y := self.v) is not None:
            z: T = y
            return 1
        return 0


def told(a: int | None) -> str:
    return "none" if a is None else str(a)


def through_local[T](y: T) -> T:
    # (x is a T after the assignment: read back as one, its None too)
    x: T | None = None
    x = y
    return x


def inner[T](y: T) -> Iterator[T]:
    yield y


def outer[T](y: T) -> Iterator[T | None]:
    yield from inner(y)


def handed_on[T](y: T) -> str:
    return str([a is None for a in outer(y)])


class Lazy[T]:
    def __init__(self, v: T) -> None:
        self.v = v
        self.got: T | None = None

    def get(self) -> T:
        self.got = self.v
        return self.got


def read_back(n: int | None, c: C | None) -> None:
    print(told(through_local(n)), through_local(c) is None, told(Lazy(n).get()), Lazy(C(3)).get().n)
    print(handed_on(n), handed_on(c))

def main() -> None:
    n: int | None = None
    s: list[int | None] = [None, 1]
    print(f(n), g(n), h(s), f(1), g("a"), h([1, 2]))
    c: Cell[int | None] = Cell()
    print(c.put(None), c.put(4), c.get(), c.swap(None), c.swap(3), c.get_or(9), c.walrus())
    c.put(None)
    print(c.get_or(9), c.walrus())
    a: Cell[Any] = Cell()
    print(a.put(None), a.put("q"), a.swap(None) is None, a.swap(3) is None, a.get_or(9) is None, a.walrus(), f(a.v), f(a.get()))
    try:
        c.get()
    except AssertionError as e:
        print("assert", e)
    read_back(None, None)
    read_back(7, C(1))


main()
