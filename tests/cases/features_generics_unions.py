"""Generics, unions and aliases, grouped: PEP 695 generic functions and classes, bounds and
constraints, generic values passed where a concrete type is expected; union and Optional
types narrowed by isinstance, `is None` and in a loop; unions as dict keys; type aliases
(implicit and TypeAlias) and Callable values."""
from collections.abc import Callable
from typing import Optional, TypeAlias, Union


class Shape:
    def __init__(self, name: str) -> None:
        self.name = name

    def area(self) -> float:
        return 0.0


class Square(Shape):
    def __init__(self, side: float) -> None:
        super().__init__("square")
        self.side = side

    def area(self) -> float:
        return self.side * self.side


class Box[T]:
    def __init__(self, item: T) -> None:
        self.item = item

    def get(self) -> T:
        return self.item


def first[T](xs: list[T]) -> T:
    return xs[0]


def pair[T, U](a: T, b: U) -> tuple[T, U]:
    return (a, b)


def double[T: (int, float)](x: T) -> T:
    return x + x


def describe[T: Shape](s: T) -> str:
    return s.name + ":" + str(s.area())


Vec = tuple[float, float]
Path: TypeAlias = list[Vec]
Score = Union[int, str]
Maybe = Optional[Shape]


def norm(p: Vec) -> float:
    return p[0] * p[0] + p[1] * p[1]


def show(v: Score) -> str:
    if isinstance(v, int):
        return "int " + str(v + 1)
    return "str " + v.upper()


def maybe_area(s: Maybe) -> float:
    if s is None:
        return -1.0
    return s.area()


def kind(v: int | str | None) -> str:
    if v is None:
        return "none"
    if isinstance(v, int):
        return "int " + str(v * 2)
    return "str " + v


def lookup(d: dict[int | str, str], k: int | str) -> str:
    return d[k]


def main() -> None:
    print(first([1, 2, 3]), first(["a", "b"]), pair(1, "x"), pair(2.5, True))
    b1 = Box(10)
    b2 = Box("text")
    print(b1.get() + 1, b2.get().upper())
    b3: Box[float] = Box(1.5)
    print(b3.get() * 2)
    print(double(3), double(2.5), describe(Square(3.0)))

    p: Path = [(1.0, 2.0), (3.0, 4.0)]
    print(norm(p[0]), norm(p[1]))
    print(show(4), show("hi"))
    print(maybe_area(None), maybe_area(Square(2.0)), maybe_area(Shape("base")))
    print(kind(None), kind(5), kind("z"))

    d: dict[int | str, str] = {1: "one", "two": "two"}
    print(lookup(d, 1), lookup(d, "two"))
    vals: list[int | str] = [1, "a", 2]
    print(vals)
    for v in vals:
        if isinstance(v, int):
            print("n", v + 10)
        else:
            print("s", v.upper())

    f: Callable[[list[int]], int] = first
    print(f([7, 8]))
    u: int | str = 5
    print(isinstance(u, (int, str)), isinstance(u, int), isinstance(u, str))


main()
