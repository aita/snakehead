"""Classes and runtime type information, grouped: inheritance and super().__init__ and
super().m(); overrides; __str__, __repr__, __format__, __eq__ and __hash__ of one's own;
dataclasses (defaults, default_factory, init=False, frozen/order, kw_only, InitVar,
__post_init__, replace/astuple/asdict/fields); Enum, IntEnum, StrEnum and Flag; type(),
isinstance (also with a tuple), issubclass, and hasattr/getattr/setattr with constant names."""
from dataclasses import InitVar, asdict, astuple, dataclass, field, fields, replace
from enum import Enum, Flag, IntEnum, StrEnum, auto
from typing import ClassVar


class Shape:
    parts: ClassVar[int] = 2

    def __init__(self, name: str) -> None:
        self.name = name

    def area(self) -> float:
        return 0.0

    def describe(self) -> str:
        return self.name + " " + str(self.area())

    def __str__(self) -> str:
        return "Shape(" + self.name + ")"


class Circle(Shape):
    def __init__(self, r: float) -> None:
        super().__init__("circle")
        self.r = r

    def area(self) -> float:
        return 3.0 * self.r * self.r

    def describe(self) -> str:
        return "C:" + super().describe()


class Counter:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, Counter):
            return NotImplemented
        return self.n == other.n

    def __hash__(self) -> int:
        return self.n % 7

    def __repr__(self) -> str:
        return "Counter(" + str(self.n) + ")"

    def __format__(self, spec: str) -> str:
        return format(self.n, spec)


@dataclass
class Point:
    x: int
    y: int = 0

    def __post_init__(self) -> None:
        if self.y < 0:
            self.y = 0


@dataclass
class Bag:
    items: list[int] = field(default_factory=list)
    label: str = "bag"
    total: int = field(init=False, default=0)


@dataclass(frozen=True, order=True)
class Rank:
    score: int
    name: str


@dataclass(kw_only=True)
class Options:
    verbose: bool = False
    level: int = 1


@dataclass
class WithInitVar:
    x: int
    scale: InitVar[int]

    def __post_init__(self, scale: int) -> None:
        self.x = self.x * scale


class Color(Enum):
    RED = 1
    GREEN = 2
    BLUE = 3


class Level(IntEnum):
    LOW = 1
    HIGH = 3


class Suit(StrEnum):
    HEARTS = auto()
    SPADES = auto()


class Perm(Flag):
    R = auto()
    W = auto()
    X = auto()


def main() -> None:
    s = Shape("base")
    c = Circle(2.0)
    print(s.describe(), c.describe(), str(s), c.area())
    print(Shape.parts, c.parts, Circle.parts)

    a = Counter(3)
    b = Counter(4)
    print(a == Counter(3), a == b, f"{a:04d}", repr(a))
    seen = {a: "x", Counter(3): "y"}
    print(len(seen), seen[Counter(3)])

    p = Point(1, 5)
    p2 = Point(2, -1)
    print(p, p2, p == Point(1, 5), p != p2)
    bag = Bag()
    bag.items.append(1)
    print(bag, Bag([1, 2], "b").items)
    r1 = Rank(10, "a")
    r2 = Rank(20, "b")
    print(r1, r1 < r2, r1 <= r1, r2 > r1)
    print(Options(verbose=True))
    print(WithInitVar(3, 4))

    print(Color.RED, Color["BLUE"], Color(2), Color.RED.name, Color.RED.value, len(Color))
    print([x for x in Color], Color.RED == Color.RED, Color.RED is Color.RED)
    print(Level.HIGH + 1, Level.LOW < Level.HIGH, int(Level.LOW), str(Level.HIGH))
    spades: str = "spades"
    print(Suit.HEARTS, Suit.HEARTS.value, Suit.HEARTS.upper(), Suit.SPADES == spades)
    p3 = Perm.R | Perm.X
    print(p3, Perm.R in p3, Perm.W in p3, bool(p3), len(Perm))

    print(type(c).__name__, type(c) is Circle, isinstance(c, Circle), isinstance(c, Shape))
    print(isinstance(c, (Circle, Shape)), issubclass(Circle, Shape), issubclass(Circle, Counter))
    print(type(3).__name__, type("x").__name__, type(True).__name__, type(None).__name__)
    print(type(Color.RED).__name__, type(p).__name__)
    print(hasattr(c, "r"), getattr(c, "r"), hasattr(c, "name"), getattr(c, "name"))
    setattr(c, "r", 3.0)
    print(c.r, c.area())
    print(replace(p, y=9), astuple(p), asdict(p))
    print([f.name for f in fields(Point)])
    print(Point(1) is Point(1), c is c, c is not s)


main()
