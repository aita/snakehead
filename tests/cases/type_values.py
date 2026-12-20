from dataclasses import dataclass
from enum import Enum
from typing import Any


class Shape:
    def __init__(self, size: int) -> None:
        self.size = size

    def area(self) -> int:
        return 0


class Square(Shape):
    def area(self) -> int:
        return self.size * self.size


class Line(Shape):
    def area(self) -> int:
        return 0


class Color(Enum):
    RED = 1


@dataclass
class Factory:
    kind: type[Shape]
    fallback: type[Shape] | None = None

    def make(self, n: int) -> Shape:
        return self.kind(n)


def pick(name: str) -> type[Shape]:
    table: dict[str, type[Shape]] = {"square": Square, "line": Line}
    return table[name]


def make(t: type[Shape], n: int) -> Shape:
    return t(n)


def main() -> None:
    kinds: list[type[Shape]] = [Square, Line, Shape]
    for k in kinds:
        s = k(3)
        print(k.__name__, s.area(), isinstance(s, Square), type(s) is k)
    print(kinds)
    f = Factory(Square)
    print(f.make(4).area(), f.fallback is None)
    print(f)
    print(pick("line").__name__, make(Square, 5).area())
    t: type[Shape] = pick("square")
    print(t == Square, t != Line, issubclass(t, Shape), issubclass(Shape, t))
    a: Any = Square
    print(a is Square, a is Line)
    e: type[Color] = Color
    print(e.__name__)
    i: type[int] = int
    print(i.__name__, i)
    print(kinds[0])
    print(f.kind.__name__, f.kind.__module__)


if __name__ == "__main__":
    main()
