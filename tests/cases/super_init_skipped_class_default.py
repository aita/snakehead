"""A dataclass above a class whose __init__ may skip the dataclass's (decision 3; the
review): a field with a constant default reads as that default on an object that has not
set it, as CPython reads the class attribute: hasattr() is True, a read, repr(), == and a class
pattern (by keyword and by position) see the default, and vars() leaves it out until something
assigns it. A field outside __init__ (field(init=False, default=...)) is not assigned by the
generated __init__, so vars() lists it only once __post_init__ or a later write sets it, in that
place; the same under a plain subclass with a late field. A default_factory field has no class
attribute (CPython's AttributeError where it is not set: not read here)."""

from dataclasses import dataclass, field


@dataclass
class Pair:
    x: int
    y: str = "d"


class Maybe(Pair):
    def __init__(self, ready: bool) -> None:
        self.ready = ready
        if ready:
            super().__init__(1, "a")


def names(p: Pair) -> list[str]:
    out: list[str] = []
    for k, v in vars(p).items():
        out.append(k)
    return out


def what(p: Pair) -> str:
    match p:
        case Pair(1, yy):
            return "one, y=" + yy
        case Pair(y=yy):
            return "y=" + yy
        case _:
            return "none"


@dataclass
class Point:
    x: int
    w: int = field(init=False, default=0)
    y: int = 2
    tags: int = field(default_factory=lambda: 5)

    def __post_init__(self) -> None:
        if self.x > 5:
            self.w = 9


class Some(Point):
    def __init__(self, go: bool, x: int) -> None:
        self.s = 1
        if go:
            super().__init__(x)


class Late(Point):
    def __init__(self) -> None:
        self.f = 0
        super().__init__(8)
        self.g = 3
        self.z = 4


def pnames(p: Point) -> list[str]:
    out: list[str] = []
    for k, v in vars(p).items():
        out.append(k)
    return out


def main() -> None:
    c: Pair = Maybe(False)
    d: Pair = Maybe(False)
    print(hasattr(c, "y"), hasattr(c, ["y"][0]), c.y, names(c), what(c))
    c.x = 1
    d.x = 1
    print(repr(c), c == d, names(c), what(c))
    c.y += "e"
    print(c.y, names(c), what(c), c == d)
    print(repr(Maybe(True)), what(Maybe(True)), names(Maybe(True)))
    a: Point = Some(True, 7)
    b: Point = Some(True, 3)
    e: Point = Some(False, 0)
    print(pnames(a), pnames(b), pnames(e), a.w, b.w, e.w, e.y)
    b.w = 4
    setattr(e, ["w"][0], 1)
    print(pnames(b), pnames(e), e.w, hasattr(e, "y"))
    late: Point = Late()
    print(pnames(late), late.w)


if __name__ == "__main__":
    main()
