"""typing.cast where the compiler proves it (C6, SPEC.md 3.4): the value is one already, a
subclass to a base class, a value to a union or an Optional holding its type; the cast changes
nothing. snakehead.narrow is the checked form: the value as the class, or TypeError."""
from typing import Any, cast

from snakehead.types import narrow


class Shape:
    def area(self) -> float:
        return 0.0


class Square(Shape):
    def __init__(self, side: float) -> None:
        self.side = side

    def area(self) -> float:
        return self.side * self.side


class Circle(Shape):
    def __init__(self, r: float) -> None:
        self.r = r


def pick(s: Square) -> Shape:
    return cast(Shape, s)


def maybe(s: Square) -> Shape | None:
    return cast(Shape | None, s)


def widen(n: int) -> int | str:
    return cast(int | str, n)


def describe(v: int | str | None) -> str:
    return f"{v}"


def as_square(s: Shape) -> Square:
    return narrow(Square, s)


def as_int(v: Any) -> int:
    return narrow(int, v)


def main() -> None:
    print(pick(Square(2.0)).area(), type(pick(Square(1.0))).__name__)
    print(maybe(Square(3.0)) is not None)
    w = widen(4)
    print(describe(w), describe(cast(int | str | None, "x")))
    print(as_square(Square(1.5)).side)
    try:
        as_square(Circle(1.0))
    except TypeError as e:
        print("TypeError:", e)
    o: Shape | None = None
    try:
        narrow(Shape, o)
    except TypeError as e:
        print("TypeError:", e)
    box: Any = 41
    print(as_int(box) + 1)
    values: list[Any] = ["s", 2.5, None, [1], Square(1.0)]
    for a in values:
        try:
            as_int(a)
        except TypeError as e:
            print("TypeError:", e)
    s: Any = "text"
    print(narrow(str, s).upper(), narrow(float, 2.5) * 2)
    xs: Any = [1, "a"]
    print(len(narrow(list, xs)))
    u: int | str = "u"
    print(narrow(str, u) + "!")
    try:
        narrow(int, u)
    except TypeError as e:
        print("TypeError:", e)
    sq: Any = Square(2.0)
    print(narrow(Square, sq).area())
    try:
        narrow(Circle, sq)
    except TypeError as e:
        print("TypeError:", e)


main()
