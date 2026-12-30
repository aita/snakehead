"""Fields a class body declares: `x: T` alone."""

from __future__ import annotations

from dataclasses import dataclass, field


class Expr:
    """Only declares it: each subclass gives it."""

    loc: int


@dataclass
class Num(Expr):
    value: int
    loc: int = field(compare=False, repr=False)


@dataclass
class Add(Expr):
    left: Expr
    right: Expr
    loc: int = field(compare=False, repr=False)


@dataclass
class Bare(Expr):
    name: str


class Own(Expr):
    def __init__(self, loc: int) -> None:
        self.loc = loc


class Point:
    x: int
    y: int
    name: str

    def __init__(self, x: int, y: int) -> None:
        self.x = x
        self.y = y

    def total(self) -> int:
        return self.x + self.y


class Named(Point):
    extra: list[str]
    x: int

    def __init__(self) -> None:
        super().__init__(1, 2)
        self.extra = ["a"]


class Box[T]:
    item: T
    size: int

    def __init__(self, item: T) -> None:
        self.item = item


class Counted(Point):
    """Inherits the __init__, and declares one more."""

    count: int


class Failure(Exception):
    code: int

    def __init__(self, code: int) -> None:
        super().__init__(f"code {code}")
        self.code = code


class Shape:
    """A declaration with its value after it is the class's constant, which a subclass may give another."""

    sides: int
    label: str
    sides = 0
    label = "shape"

    def shown(self) -> str:
        return f"{self.label} {self.sides}"


class Square(Shape):
    sides = 4


def where(e: Expr) -> int:
    return e.loc


def try_where(e: Expr) -> str:
    try:
        return str(where(e))
    except AttributeError as x:
        return str(x)


def listed(p: Point) -> str:
    out = ""
    for k, v in vars(p).items():
        out += k.upper() if isinstance(v, str) else k
    return out


def main() -> None:
    a = Add(Num(1, 10), Num(2, 20), 30)
    print(where(a), where(a.left))
    for e in [Bare("b"), Own(5), Expr(), a]:
        print(try_where(e))
    print(Shape().shown(), Square().shown(), Square.sides)
    b = Bare("c")
    d = Bare("d")
    b.loc = 7
    print(b, where(b), hasattr(d, "loc"), hasattr(b, "loc"))
    p = Point(3, 4)
    print(p.total())
    try:
        print(p.name)
    except AttributeError as x:
        print(x)
    print(listed(p))
    p.name = "p"
    print(p.name, listed(p))
    b2 = Box("s")
    print(b2.item, hasattr(b2, "size"))
    b2.size = len(b2.item)
    print(b2.size)
    c = Counted(5, 6)
    try:
        c.count += 1
    except AttributeError as x:
        print(x)
    c.count = c.total()
    print(c.count)
    n = Named()
    print(n.total(), n.extra)
    try:
        raise Failure(4)
    except Failure as f:
        print(f, f.code)


if __name__ == "__main__":
    main()
