"""Runtime type information: isinstance() and `type(x) is C` narrowing an object of a base
class to a subclass, type(x) as a value (its __name__, __qualname__, __module__ and its text),
and the types of values that carry no descriptor (value dataclasses, Enums, built-ins). A
TypedDict is a dict at run time and a Literal its value's type; a dataclass hierarchy's ==
and repr go by the object's own class, and a ClassVar is an attribute."""
from dataclasses import dataclass
from enum import Enum
from typing import ClassVar, Literal, TypedDict


class Shape:
    def __init__(self, name: str) -> None:
        self.name = name

    def area(self) -> float:
        return 0.0


class Circle(Shape):
    def __init__(self, r: float) -> None:
        super().__init__("circle")
        self.r = r

    def area(self) -> float:
        return 3.0 * self.r * self.r


class Square(Shape):
    def __init__(self, side: float) -> None:
        super().__init__("square")
        self.side = side

    def area(self) -> float:
        return self.side * self.side


class Cube(Square):
    def __init__(self, side: float, depth: int) -> None:
        super().__init__(side)
        self.depth = depth


class Holder:
    def __init__(self, item: Shape | None) -> None:
        self.item = item


@dataclass(frozen=True)
class Point:
    x: int
    y: int


class Color(Enum):
    RED = 1
    GREEN = 2


class Movie(TypedDict):
    title: str


@dataclass
class Unit:
    name: str
    LIMIT: ClassVar[int] = 3


@dataclass
class Tank(Unit):
    armor: int = 5


def structural() -> None:
    m: Movie = {"title": "Alien"}
    mode: Literal["fast", "slow"] = "fast"
    print(type(m), type(m) is dict, type(mode), type(mode) is str)
    units: list[Unit] = [Unit("u"), Tank("t", 9)]
    for u in units:
        print(u, type(u).__name__, u == Tank("t", 9), hasattr(u, "LIMIT"), getattr(u, "LIMIT"), getattr(u, "armor", -1))
        if type(u) is Tank:
            print("armor", u.armor)


def describe(s: Shape) -> str:
    # a downcast after isinstance(): the subclass's fields are read through it
    if isinstance(s, Cube):
        return f"cube {s.side} x {s.depth}"
    if isinstance(s, Circle):
        return f"circle of radius {s.r}"
    if isinstance(s, Square):
        return f"square of side {s.side}"
    return "some shape"


def exact(s: Shape) -> str:
    # type(x) is C: exactly C, not a subclass
    if type(s) is Square:
        return "exactly a square, side " + str(s.side)
    if type(s) == Cube:
        return "exactly a cube, depth " + str(s.depth)
    if type(s) is not Circle:
        return "not a circle: " + type(s).__name__
    return "a circle"


def either(s: Shape | None) -> str:
    # isinstance(x, (C, D)) of an optional: narrowed to the class both derive from
    if isinstance(s, (Square, Cube)):
        return "a square or a cube of side " + str(s.side)
    if s is None:
        return "nothing"
    if not isinstance(s, Circle):
        return "another shape"
    return "a circle of radius " + str(s.r)


def held(h: Holder) -> float:
    # a field narrowed by isinstance(), read again where it is used
    if isinstance(h.item, Square):
        return h.item.side
    if isinstance(h.item, Circle) and h.item.r > 1.0:
        return h.item.r
    return -1.0


def attributes(s: Shape) -> None:
    # constant names: the class's own attributes when compiling, a subclass's from the descriptor
    print(getattr(s, "area")(), hasattr(s, "r"), getattr(s, "side", 0.0), getattr(s, "name"))
    if hasattr(s, "depth"):
        setattr(s, "depth", s.depth + 1)
        print("depth", getattr(s, "depth"))


def main() -> None:
    shapes: list[Shape] = [Circle(2.0), Square(3.0), Cube(4.0, 5), Shape("blob")]
    for s in shapes:
        print(describe(s), "|", exact(s), "|", either(s))
        attributes(s)
        print(type(s), type(s).__name__, type(s).__qualname__, type(s).__module__)
        print(f"{type(s)} {s.area()}")
    print(either(None))
    t = type(shapes[1])
    print(t is Square, t is Shape, t == type(shapes[2]), str(t), repr(t))
    print(held(Holder(Square(7.0))), held(Holder(Circle(2.5))), held(Holder(Circle(0.5))), held(Holder(None)))
    print(isinstance(shapes[2], Shape), isinstance(shapes[2], Square))
    p = Point(1, 2)
    c = Color.GREEN
    n = 3
    f = 2.5
    b = True
    text = "x"
    xs = [1, 2]
    print(type(p), type(p).__name__, type(p) is Point, type(c), type(c) is Color, type(c).__name__)
    print(type(n), type(f), type(b), type(text), type(xs), type(None), type(b) is int, type(n) is int)
    print(Shape.__name__, Cube.__qualname__, Circle.__module__)
    structural()


if __name__ == "__main__":
    main()
