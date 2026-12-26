# `T | None` of a type parameter where T holds None itself (an optional, Any): its None is the None of `T | None`.
from typing import Any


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


main()
