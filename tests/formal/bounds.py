"""Values of a bounded type parameter and of a Protocol, read out of a list: of their own class, not the
bound's; and an override that takes its hints from the method it overrides."""
from typing import Protocol


class Shape:
    def __init__(self, n: int) -> None:
        self.n = n

    def size(self) -> int:
        return self.n


class Sq(Shape):
    def size(self) -> int:
        return self.n * 2


def larger[T: Shape](xs: list[T]) -> int:
    return xs[0].size() + xs[0].n


class A:
    def __init__(self) -> None:
        self.pad = 1
        self.name = "a"


class B(A):
    def __init__(self) -> None:
        super().__init__()
        self.more = [1]


class C:
    def __init__(self) -> None:
        self.name = "c"


class Named(Protocol):
    name: str


def put(xs: list[Named], y: Named) -> None:
    for x in xs:
        x.name = x.name + "!"
        x.name += "?"
    y.name = "y"


class Reader:
    def read(self, at: int | None) -> int | None:
        return at


class Three(Reader):
    def read(self, at):
        return 3


def main() -> None:
    print(larger([Sq(1)]), larger([Shape(1)]))
    a = A()
    b = B()
    c = C()
    put([a, b, c], b)
    put([c], a)
    print(a.name, b.name, c.name, a.pad, b.more)
    for r in [Reader(), Three()]:
        print(r.read(None), r.read(1))


main()
