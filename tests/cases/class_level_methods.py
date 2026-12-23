"""@staticmethod and @classmethod of ordinary classes: called on the class, on an object, on
`cls`, on type(x) and through super(); overridden; inherited; as values; generators."""
from collections.abc import Callable, Iterator
from dataclasses import dataclass, field


class Temperature:
    def __init__(self, degrees: float, label: str = "t") -> None:
        self.degrees = degrees
        self.label = label

    @staticmethod
    def to_celsius(f: float) -> float:
        return (f - 32) * 5 / 9

    @staticmethod
    def names(n: int, sep: str = ",") -> str:
        """a default and a keyword"""
        return sep.join(["t" + str(i) for i in range(n)])

    @classmethod
    def from_fahrenheit(cls, f: float) -> "Temperature":
        return cls(cls.to_celsius(f), label="f")

    @classmethod
    def zero(cls) -> "Temperature":
        return cls(0.0)

    @classmethod
    def many(cls, n: int) -> "list[Temperature]":
        out: list[Temperature] = []
        for i in range(n):
            self = cls(float(i))
            self.label += str(i)
            out.append(self)
        return out

    def show(self) -> str:
        return f"{type(self).__name__}({self.degrees:.1f}, {self.label}, {self.names(2)})"


class Reading(Temperature):
    def __init__(self, degrees: float, label: str = "r", scale: int = 2) -> None:
        super().__init__(degrees * scale, label)
        self.scale = scale

    @staticmethod
    def names(n: int, sep: str = ",") -> str:
        return "R" + sep + str(n)


class Strict(Temperature):
    """its __init__ takes another argument, which the class methods of the base do not pass"""

    def __init__(self, degrees: float, label: str, extra: int) -> None:
        super().__init__(degrees, label)
        self.extra = extra


class NoKeyword(Temperature):
    def __init__(self, degrees: float) -> None:
        super().__init__(degrees, "nk")


class Shape:
    @classmethod
    def kind(cls) -> str:
        return "shape"

    @classmethod
    def describe(cls, prefix: str) -> str:
        return prefix + cls.kind() + "/" + cls.__name__

    @classmethod
    def build(cls) -> "Shape":
        return cls()

    def about(self) -> str:
        return self.describe("a ") + "|" + type(self).describe("t ") + "|" + self.kind()


class Square(Shape):
    @classmethod
    def kind(cls) -> str:
        return "square<" + super().kind() + ">"


class Unit(Square):
    pass


@dataclass
class Point:
    x: int
    y: int = 7
    tags: list[str] = field(default_factory=list)

    @classmethod
    def origin(cls) -> "Point":
        return cls(0, 0)

    @classmethod
    def on_axis(cls, x: int) -> "Point":
        p = cls(x=x)
        p.tags.append("axis")
        return p

    @staticmethod
    def dist(a: "Point", b: "Point") -> int:
        return abs(a.x - b.x) + abs(a.y - b.y)


@dataclass
class Point3(Point):
    z: int = 9


@dataclass(frozen=True)
class Vec:
    x: float
    y: float

    @classmethod
    def unit(cls) -> "Vec":
        return cls(1.0, 0.0)

    @staticmethod
    def dot(a: "Vec", b: "Vec") -> float:
        return a.x * b.x + a.y * b.y

    def norm2(self) -> float:
        return self.dot(self, self)


class Counter:
    def __init__(self, start: int) -> None:
        self.start = self.clamp(start)
        self.step = self.default_step()

    @staticmethod
    def clamp(n: int) -> int:
        return n if n > 0 else 0

    @classmethod
    def default_step(cls) -> int:
        return len(cls.__name__)

    @staticmethod
    def upto(n: int) -> Iterator[int]:
        for i in range(n):
            yield i * i

    @classmethod
    def named(cls, n: int) -> Iterator[str]:
        for i in range(n):
            yield f"{cls.__name__}{i}"
            yield str(cls(i).start)


class Sub(Counter):
    pass


class ParseError(Exception):
    @classmethod
    def at(cls, line: int) -> "ParseError":
        return cls(f"line {line}")

    @staticmethod
    def code() -> int:
        return 65


class EmptyInput(ParseError):
    pass


def apply(f: Callable[[int], int], n: int) -> int:
    return f(n)


def attempt(make: Callable[[], Temperature]) -> None:
    try:
        print(make().show())
    except TypeError as e:
        print("TypeError:", e)


def main() -> None:
    print(Temperature.to_celsius(212.0), Temperature.names(3), Temperature.names(2, sep="-"))
    t = Temperature.from_fahrenheit(50.0)
    print(t.show(), t.to_celsius(32.0))
    for x in [Temperature.zero(), Reading.zero(), Reading.from_fahrenheit(50.0)]:
        print(x.show(), x.zero().show(), type(x).__name__)
    print([m.label for m in Temperature.many(3)], [m.show() for m in Reading.many(2)])
    attempt(Strict.zero)
    attempt(lambda: Strict.from_fahrenheit(1.0))
    attempt(lambda: NoKeyword.from_fahrenheit(1.0))
    attempt(NoKeyword.zero)
    attempt(Reading.zero)

    shapes: list[Shape] = [Shape(), Square(), Unit(), Unit.build(), Shape.build()]
    for s in shapes:
        print(s.about(), type(s).build().kind())
    print(Shape.describe("x "), Square.describe("x "), Unit.describe("x "))

    print(Point.origin(), Point.on_axis(4), Point3.origin(), Point3.on_axis(5))
    print(len(Point.on_axis(1).tags), len(Point.on_axis(1).tags), Point.dist(Point(1), Point(2, 3)))
    print(Vec.unit(), Vec.unit().norm2(), Vec.dot(Vec(1.0, 2.0), Vec(3.0, 4.0)))

    print(Counter(-3).start, Counter(3).step, Sub(5).start, Sub(5).step)
    print([v for v in Counter.upto(5)], [v for v in Sub(1).upto(3)])
    print([v for v in Counter.named(2)], [v for v in Sub.named(2)])

    print(apply(Counter.clamp, -4), apply(Counter(1).clamp, 4))
    maker = Shape.build
    print(maker().about())
    try:
        raise EmptyInput.at(12)
    except ParseError as e:
        print(type(e).__name__, e, e.code(), ParseError.code())


if __name__ == "__main__":
    main()
