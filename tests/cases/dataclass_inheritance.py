"""Dataclass inheritance: a dataclass deriving from a dataclass (the base's fields first, a
field redefined keeping its place with its new default, defaults before fields without them
unless keyword-only), __post_init__ inherited and overridden, a dataclass deriving from an
ordinary class (without an __init__) and an ordinary class deriving from a dataclass, with
and without an __init__ of its own. Printing and == go by the object's own class."""
from dataclasses import InitVar, dataclass, field


class Named:
    def describe(self) -> str:
        return "a thing"


@dataclass
class Shape(Named):
    name: str
    sides: int = 0

    def __post_init__(self) -> None:
        print("Shape.__post_init__", self.name)

    def describe(self) -> str:
        return self.name + " with " + str(self.sides) + " sides"


@dataclass
class Polygon(Shape):
    sides: int = 3   # redefined: keeps its place, with a new default
    color: str = "red"


@dataclass
class Square(Polygon):
    size: float = 1.0
    scale: InitVar[float] = 1.0

    def __post_init__(self, scale: float) -> None:
        print("Square.__post_init__", self.name, scale)
        self.size = self.size * scale
        self.sides = 4


@dataclass
class Tagged(Shape):
    tags: list[str] = field(default_factory=list)
    hidden: int = field(default=0, repr=False, kw_only=True)


@dataclass(kw_only=True)
class Labeled(Shape):
    label: str   # keyword-only: no default needed after defaults


class Plain(Square):
    """An ordinary class deriving from a dataclass: its generated __init__ and __repr__."""

    def area(self) -> float:
        return self.size * self.size


class Custom(Polygon):
    def __init__(self, name: str, depth: int) -> None:
        super().__init__(name, 5, "blue")
        self.depth = depth

    def describe(self) -> str:
        return "custom " + self.name


@dataclass
class Base:
    x: int
    y: int = 0


@dataclass
class Derived(Base):
    z: int = 0


@dataclass
class Node:
    value: int
    parent: "Node | None" = None


@dataclass
class Leaf(Node):
    weight: float = 0.0


def show(s: Shape) -> None:
    print(s, s.describe())


def main() -> None:
    s = Shape("blob")
    p = Polygon("tri")
    q = Square("sq", 4, "green", 2.0, 3.0)
    t = Tagged("tag", 1, ["a"], hidden=5)
    lab = Labeled("lab", label="L")
    for x in [s, p, q, t, lab]:
        show(x)
    pl = Plain("plain", size=2.0)
    print(pl, pl.area(), pl.describe())
    c = Custom("cu", 7)
    print(c, c.depth, c.describe())
    print(Base(1) == Base(1, 0), Derived(1) == Derived(1, 0, 0), Derived(1, 2, 3))
    shapes: list[Shape] = [Shape("a", 3), Polygon("a", 3, "red")]
    print(shapes[0] == shapes[1], shapes[0] == Shape("a", 3), shapes[1] == Polygon("a", 3, "red"))
    print(Shape("a", 3) in shapes)
    root = Node(1)
    leaf = Leaf(2, root, 0.5)
    print(leaf, leaf.parent, Leaf(3, leaf))


if __name__ == "__main__":
    main()
