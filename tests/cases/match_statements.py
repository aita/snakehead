"""match statements: literal, capture, wildcard, value (Enum members, constants), class
patterns with positional (a dataclass's __match_args__) and keyword sub-patterns, nested
ones, sequence patterns over lists and tuples (with *rest), mapping patterns with **rest,
`|` alternatives, `as`, guards, a subject written as a tuple, and the narrowing of each case.
An Enum or union match that covers every member needs no `case _`."""
from dataclasses import dataclass
from enum import Enum


class Color(Enum):
    RED = 1
    GREEN = 2
    BLUE = 3


@dataclass
class Point:
    x: int
    y: int


@dataclass
class Line:
    start: Point
    end: Point


@dataclass
class Circle:
    center: Point
    r: float


class Box:
    def __init__(self, w: int, h: int) -> None:
        self.w = w
        self.h = h


def http(status: int) -> str:
    match status:
        case 200:
            return "OK"
        case 301 | 302:
            return "moved"
        case 404:
            return "not found"
        case code if code >= 500:
            return f"server error {code}"
        case _:
            return "other"


def color_name(c: Color) -> str:
    match c:
        case Color.RED:
            return "red"
        case Color.GREEN:
            return "green"
        case Color.BLUE:
            return "blue"


def warm(c: Color) -> bool:
    match c:
        case Color.RED | Color.GREEN:
            return True
        case _:
            return False


def where(p: Point) -> str:
    match p:
        case Point(x=0, y=0):
            return "origin"
        case Point(0, y):
            return f"on the y axis at {y}"
        case Point(x, 0):
            return f"on the x axis at {x}"
        case Point(x, y) if x == y:
            return f"on the diagonal at {x}"
        case Point(x=x, y=y):
            return f"at {x}, {y}"


def shape(s: Point | Line | Circle | Box | None) -> str:
    match s:
        case None:
            return "nothing"
        case Point(x, y):
            return f"point {x} {y}"
        case Line(Point(x=0, y=0), end):
            return f"line from the origin to {end.x} {end.y}"
        case Line(start=Point(x=x1), end=Point(x=x2)) if x1 == x2:
            return f"vertical line at {x1}"
        case Line():
            return "line"
        case Circle(center=c, r=r) if r > 5.0:
            return f"big circle at {c.x} {c.y}"
        case Circle() as circle:
            return f"circle of {circle.r}"
        case Box(w=w, h=h):
            return f"box {w}x{h}"


def flag(b: bool) -> str:
    match b:
        case True:
            return "yes"
        case False:
            return "no"


def value(v: int | str | float | None) -> str:
    match v:
        case 0:
            return "zero"
        case 1.5:
            return "one and a half"
        case "":
            return "empty"
        case int(n) if n < 0:
            return f"negative {n}"
        case int(n):
            return f"int {n + 1}"
        case str() as s:
            return "str " + s.upper()
        case float(f):
            return f"float {f * 2}"
        case None:
            return "none"


def command(words: list[str]) -> str:
    match words:
        case []:
            return "nothing"
        case ["go", direction]:
            return "going " + direction
        case ["take", "the", item] | ["take", item]:
            return "taking " + item
        case ["drop", *items]:
            return "dropping " + ", ".join(items)
        case [first, *middle, last] if len(middle) > 1:
            return f"{first} ... {last} ({len(middle)} between)"
        case [only]:
            return "just " + only
        case [*_]:
            return f"{len(words)} words"


def pair(t: tuple[int, int]) -> str:
    match t:
        case (0, 0):
            return "origin"
        case (0, y):
            return f"y {y}"
        case (x, 0) if x > 0:
            return f"positive x {x}"
        case (x, y):
            return f"{x}, {y}"


def nested(points: list[Point]) -> str:
    match points:
        case [Point(x=0, y=0), *rest]:
            return f"starts at the origin, {len(rest)} more"
        case [Point(x=x), Point(x=x2)] if x == x2:
            return "two in a column"
        case [p, *_]:
            return f"starts at {p.x} {p.y}"
        case _:
            return "none"


def grid(x: int, y: int) -> str:
    match x, y:
        case 0, 0:
            return "corner"
        case 0, _:
            return "left edge"
        case _, 0:
            return "top edge"
        case (a, b) if a == b:
            return "diagonal"
        case _:
            return "inside"


def settings(d: dict[str, int]) -> str:
    match d:
        case {"width": w, "height": h, **others}:
            return f"{w}x{h} and {len(others)} more"
        case {"width": 0}:
            return "no width"
        case {"width": w}:
            return f"width {w}"
        case {}:
            return f"{len(d)} other settings"


def maybe(n: int | None) -> int:
    match n:
        case None:
            return -1
        case int(k):
            return k * 2


def rows(table: list[tuple[str, int]]) -> list[str]:
    out: list[str] = []
    for row in table:
        match row:
            case (name, 0):
                out.append(name + " has none")
                continue
            case (name, count) if count > 100:
                out.append(name + " has many")
            case (name, count):
                out.append(f"{name} has {count}")
    return out


def main() -> None:
    for s in [200, 301, 302, 404, 503, 418]:
        print(s, http(s))
    for c in Color:
        print(color_name(c), warm(c))
    for p in [Point(0, 0), Point(0, 5), Point(3, 0), Point(4, 4), Point(1, 2)]:
        print(where(p))
    shapes: list[Point | Line | Circle | Box | None] = [
        None, Point(1, 2), Line(Point(0, 0), Point(3, 4)), Line(Point(2, 1), Point(2, 9)),
        Line(Point(1, 1), Point(2, 2)), Circle(Point(1, 1), 7.5), Circle(Point(0, 0), 1.0), Box(3, 4)]
    for sh in shapes:
        print(shape(sh))
    print(flag(True), flag(False))
    values: list[int | str | float | None] = [0, 1.5, "", -3, 41, "abc", 2.25, None, 1, 0.0]
    for v in values:
        print(value(v))
    commands: list[list[str]] = [[], ["go", "north"], ["take", "the", "lamp"], ["take", "key"], ["drop", "a", "b"],
                                 ["a", "b", "c", "d"], ["look"], ["a", "b"], ["drop"]]
    for ws in commands:
        print(command(ws))
    for t in [(0, 0), (0, 3), (5, 0), (-5, 0), (2, 3)]:
        print(pair(t))
    print(nested([Point(0, 0), Point(1, 1), Point(2, 2)]))
    print(nested([Point(3, 1), Point(3, 7)]))
    print(nested([Point(3, 1)]))
    print(nested([]))
    for x, y in [(0, 0), (0, 2), (2, 0), (3, 3), (1, 2)]:
        print(grid(x, y))
    print(settings({"width": 3, "height": 4, "depth": 5}))
    print(settings({"width": 0}))
    print(settings({"width": 7}))
    print(settings({"depth": 1, "color": 2}))
    print(maybe(None), maybe(21))
    print(rows([("apples", 0), ("pears", 500), ("plums", 7)]))


if __name__ == "__main__":
    main()
