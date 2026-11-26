"""match class patterns that test the subject's class at run time (specification 6): a subclass
pattern where the subject's type is its base class, by the descriptor's subtype test, and class
patterns of an Any, which narrow it as isinstance does; a NamedTuple's __match_args__."""
from dataclasses import dataclass
from typing import Any, NamedTuple


@dataclass
class Shape:
    name: str


class Circle(Shape):
    def __init__(self, r: float) -> None:
        super().__init__("circle")
        self.r = r


@dataclass
class Rect(Shape):
    w: float
    h: float


class Square(Rect):
    def __init__(self, side: float) -> None:
        super().__init__("square", side, side)


class Pair(NamedTuple):
    left: int
    right: str


def pair_text(p: Pair) -> str:
    match p:
        case Pair(0, r):
            return "zero " + r
        case Pair(n, "x") if n > 5:
            return f"big x {n}"
        case Pair(right=r):
            return "other " + r


def area(s: Shape) -> float:
    match s:
        case Circle(r=r):
            return 3.0 * r * r
        case Square(w=w):
            print("a square of", w)
            return w * w
        case Rect(_, w, h) if w > 100.0:
            print("too wide")
            return 0.0
        case Rect(name, w, h):
            print("a", name)
            return w * h
        case _:
            return -1.0


def describe(x: Any) -> str:
    match x:
        case None:
            return "nothing"
        case True:
            return "yes"
        case bool(b):
            return f"bool {b}"
        case int(n) if n < 0:
            return f"negative {n}"
        case int(n):
            return f"int {n + 1}"
        case float(v):
            return f"float {v * 2}"
        case str(t):
            return f"str {t.upper()}"
        case list(xs):
            return f"list of {len(xs)}"
        case dict(d):
            return f"dict of {len(d)}"
        case Circle(r=r):
            return f"circle {r}"
        case Shape(name=nm):
            return f"shape {nm}"
        case _:
            return "something else"


def main() -> None:
    shapes: list[Shape] = [Circle(1.0), Rect("rect", 2.0, 3.0), Square(4.0), Rect("wide", 200.0, 1.0), Shape("blob")]
    for s in shapes:
        print(s.name, area(s))
    values: list[Any] = [None, True, False, -3, 7, 1.5, "hi", [1, "a"], {"k": 2}, Circle(2.0), Square(1.0), Shape("x")]
    for v in values:
        print(describe(v))
    for p in [Pair(0, "a"), Pair(9, "x"), Pair(2, "x")]:
        print(pair_text(p))


if __name__ == "__main__":
    main()
