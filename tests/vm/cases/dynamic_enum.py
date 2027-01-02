# SPDX-License-Identifier: MIT
# snakehead: mode=python
# An Enum of dynamic code: a class whose members are objects, held by variables, containers and
# attributes, and the class itself as a value (stdlib/_enum.py, Dynamic.enums).
import enum
from dataclasses import dataclass
from enum import Enum, auto


class Color(Enum):
    RED = 1
    GREEN = 2
    BLUE = 3
    CRIMSON = 1   # another name of RED

    def shout(self):
        return self.name + "!"

    @property
    def low(self):
        return self.name.lower()

    @classmethod
    def first(cls):
        return Color.RED

    @staticmethod
    def double(x):
        return x * 2


class Shape(enum.Enum):
    """Its docstring"""
    CIRCLE = "circle"
    SQUARE = (2, "square")
    HALF = 0.5
    NOTHING = None
    LIST = [1, 2]


class Auto(Enum):
    A = auto()
    B = auto()
    C = 10
    D = auto()
    E = C + 1


class Planet(Enum):
    MERCURY = (3.303e+23, 2.4397e6)
    EARTH = (5.976e+24, 6.37814e6)

    def __init__(self, mass, radius):
        self.mass = mass
        self.radius = radius

    @property
    def gravity(self):
        return 6.67300E-11 * self.mass / (self.radius * self.radius)


class Shown(Enum):
    X = 1
    Y = 2

    def __str__(self):
        return f"shown {self.value}"

    def __eq__(self, other):
        return isinstance(other, Shown) and self.value == other.value

    def __hash__(self):
        return self.value

    def __lt__(self, other):
        return self.value < other.value


class Base(Enum):
    def tell(self):
        return (self.name, self.value)


class Derived(Base):
    ONE = "one"
    TWO = "two"


class Empty(Enum):
    pass


@dataclass
class Pen:
    color: Color
    width: int = 1


def name_of(c):
    if c is Color.RED:
        return "red"
    elif c == Color.GREEN:
        return "green"
    return "other"


def matched(c):
    match c:
        case Color.RED | Color.GREEN:
            return "red or green"
        case Color.BLUE:
            return "blue"
        case _:
            return "none"


def members_of(e):
    return [(m.name, m.value) for m in e]


def attempt(f):
    try:
        print(f())
    except (ValueError, KeyError, TypeError, AttributeError) as e:
        print(type(e).__name__, e)


def typed(c: Color) -> str:
    return c.name


def main():
    c = Color.RED
    print(c, repr(c), [c], f"{c} {c!r} {c!s:>12}", str(c))
    print(c is Color.RED, c is Color.GREEN, c == Color.RED, c != Color.RED, c == 1, c in [Color.GREEN])
    print(Color.CRIMSON, Color.CRIMSON is Color.RED, Color["CRIMSON"])
    print(c.name, c.value, c.shout(), c.low, Color.first(), Color.double(4))
    print(list(Color), len(Color), [m.name for m in Color], Color.__members__)
    for m in Color:
        print(m, end=" ")
    print()
    print(Color(2), Color["BLUE"], Color(Color.GREEN))
    attempt(lambda: Color(9))
    attempt(lambda: Color("x"))
    attempt(lambda: Color["x"])
    attempt(lambda: Color.RED < Color.BLUE)
    attempt(lambda: c.nothing)
    attempt(lambda: setattr(c, "name", "x"))
    print(c in Color, 1 in Color, 9 in Color, "RED" in Color)
    print(isinstance(c, Color), isinstance(c, Shape), type(c), type(c) is Color, Color, Color.__name__)
    d = {Color.RED: "r", Color.BLUE: "b"}
    print(d, d[c], d.get(Color.GREEN), Color.CRIMSON in d, {Color.RED, Color.CRIMSON})
    print([name_of(m) for m in Color], [matched(m) for m in Color], matched(3))
    print(members_of(Color), members_of(Shape), members_of(Auto), members_of(Derived), members_of(Empty))
    e = Color
    print(e.GREEN, e["GREEN"], e(3), len(e), list(e), e.GREEN in e)
    a, b, x = Color
    print(a, b, x)
    print(Shape.SQUARE.value[1], Shape((2, "square")), Shape([1, 2]), Shape(None), Shape.HALF.value * 2)
    print(Auto.E, list(Auto))
    print(Planet.EARTH.value, Planet.EARTH.mass, round(Planet.EARTH.gravity, 2), Planet((3.303e+23, 2.4397e6)))
    print(Shown.X, [Shown.Y], f"{Shown.Y}", Shown.X == Shown(1), sorted([Shown.Y, Shown.X]), max(Shown))
    print(Derived.ONE.tell(), Derived("two"), isinstance(Derived.ONE, Base), list(Empty), bool(c))
    p = Pen(Color.BLUE)
    print(p, p.color.value, p == Pen(Color.BLUE), p == Pen(Color.RED), typed(p.color))
    p.color = Color.GREEN
    print(p, typed(Color.RED), typed(c))
    print(sorted(Color, key=lambda m: m.name), max(Color, key=lambda m: m.value), dict(enumerate(Color)))
    print(hash(c) == hash("RED"), hash(c) == hash(Color(1)), {m: m.value for m in Color})
    print(getattr(Color, "RED"), getattr(c, "value"), hasattr(Color, "PINK"), any(m.value == 2 for m in Color))


main()
