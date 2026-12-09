"""match statements and aliases, grouped: literal, capture, wildcard, value (Enum members,
constants), class patterns (positional and keyword), sequence patterns with *rest, mapping
patterns with **rest, `|`, `as` and guards; a tuple subject; narrowing a union in a case;
and type aliases (Final constants and a Literal alias) used beside them."""
from dataclasses import dataclass
from enum import Enum
from typing import Final, Literal, NamedTuple


class Color(Enum):
    RED = 1
    GREEN = 2
    BLUE = 3


class Point(NamedTuple):
    x: int
    y: int


@dataclass
class Circle:
    center: Point
    radius: int


@dataclass
class Rect:
    w: int
    h: int


LIMIT: Final = 10
Mode = Literal["fast", "slow"]
Pair = tuple[int, int]


def classify(n: int) -> str:
    match n:
        case 0:
            return "zero"
        case 1 | 2:
            return "small"
        case _ if n < 0:
            return "negative"
        case _:
            return "big"


def color(c: Color) -> str:
    match c:
        case Color.RED:
            return "red"
        case Color.GREEN:
            return "green"
        case Color.BLUE:
            return "blue"


def shape(s: Circle | Rect) -> str:
    match s:
        case Circle(center=Point(x=0, y=0), radius=r):
            return "origin circle " + str(r)
        case Circle(Point(x, y), r):
            return "circle " + str(x) + "," + str(y) + " " + str(r)
        case Rect(w=w, h=h) if w == h:
            return "square " + str(w)
        case Rect(w, h):
            return "rect " + str(w) + "x" + str(h)
        case _:
            return "?"


def seq(xs: list[int]) -> str:
    match xs:
        case []:
            return "empty"
        case [x]:
            return "one " + str(x)
        case [first, *rest]:
            total = 0
            for r in rest:
                total += r
            return "head " + str(first) + " rest " + str(total)
        case _:
            return "?"


def mapping(d: dict[str, int]) -> str:
    match d:
        case {"kind": 1, **rest}:
            return "kind1 " + str(len(rest))
        case {"kind": k}:
            return "kind " + str(k)
        case _:
            return "none"


def pair(v: Pair) -> str:
    match v:
        case (0, 0):
            return "origin"
        case (x, 0):
            return "x-axis " + str(x)
        case (0, y):
            return "y-axis " + str(y)
        case (x, y):
            return "point " + str(x) + "," + str(y)


def mode(m: Mode) -> int:
    match m:
        case "fast":
            return 1
        case "slow":
            return 0
        case _:
            return -1


def main() -> None:
    print([classify(n) for n in [0, 1, 2, 7, -3]])
    print([color(c) for c in Color])
    print(shape(Circle(Point(0, 0), 5)), shape(Circle(Point(2, 3), 1)))
    print(shape(Rect(4, 4)), shape(Rect(2, 5)))
    print(seq([]), seq([7]), seq([1, 2, 3]), seq([1, 2]))
    print(mapping({"kind": 1, "a": 2}), mapping({"kind": 5}), mapping({}))
    print(pair((0, 0)), pair((4, 0)), pair((0, 9)), pair((3, 7)))
    print(mode("fast"), mode("slow"))

    match (1, "a"):
        case (1, letter):
            print("tuple", letter)
        case _:
            print("other")

    v: int | str = 5
    match v:
        case int() as n:
            print("int", n + 1)
        case str() as s:
            print("str", s.upper())

    print(LIMIT)


main()
