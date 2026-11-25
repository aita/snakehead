"""Protocols (typing.Protocol): a class conforms by its members, with no inheritance. A
function with a Protocol parameter is a template of the argument's class (static dispatch);
a value stored as a Protocol (a local, a field, a list element, a result) is a wrapper over
the object (type erasure); an attribute of a Protocol is read and written through it. A
Protocol value passed on to a template, a Protocol conforming to another, an implementation
that raises (caught through the Protocol), and a subclass's override run through one."""
from dataclasses import dataclass
from typing import Protocol


class Shape(Protocol):
    name: str

    def area(self) -> float: ...

    def scale(self, k: float) -> None: ...


class Named(Protocol):
    name: str


class Square:
    def __init__(self, side: float) -> None:
        self.name = "square"
        self.side = side

    def area(self) -> float:
        return self.side * self.side

    def scale(self, k: float) -> None:
        self.side *= k


@dataclass
class Circle:
    name: str
    r: float

    def area(self) -> float:
        return 3.0 * self.r * self.r

    def scale(self, k: float) -> None:
        self.r *= k


class Ring(Square):
    def area(self) -> float:
        return 1.0


class TooBig(Exception):
    pass


class Fragile:
    def __init__(self) -> None:
        self.name = "fragile"

    def area(self) -> float:
        raise TooBig()

    def scale(self, k: float) -> None:
        pass


class Scene:
    def __init__(self, main: Shape) -> None:
        self.main = main
        self.all: list[Shape] = [main]

    def add(self, s: Shape) -> None:
        self.all.append(s)


def describe(s: Shape) -> str:
    return s.name + " " + str(s.area())


def label(n: Named) -> str:
    return "<" + n.name + ">"


def grow(s: Shape) -> Shape:
    s.scale(2.0)
    s.name = s.name.upper()
    return s


def total(shapes: list[Shape]) -> float:
    t = 0.0
    for s in shapes:
        t += s.area()
    return t


def safe_area(s: Shape) -> float:
    try:
        return s.area()
    except TooBig:
        return -1.0


def main() -> None:
    sq = Square(2.0)
    c = Circle("circle", 1.0)
    print(describe(sq), describe(c), label(sq), label(c))
    scene = Scene(sq)
    scene.add(c)
    scene.add(Ring(5.0))
    print(total(scene.all), describe(scene.main))
    g = grow(c)
    print(g.name, c.name, c.r, g.area())
    first: Shape = scene.all[0]
    print(label(first), describe(first))
    print(safe_area(Fragile()), safe_area(sq))
    shapes: list[Shape] = [Square(1.0), Fragile()]
    print(safe_area(shapes[1]), len(shapes))


if __name__ == "__main__":
    main()
