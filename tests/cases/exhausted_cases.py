"""Cases that leave no value: assert_never() after them, where class patterns capture every field they name, and after
isinstance() and `is None` tests."""
from dataclasses import dataclass
from enum import Enum
from typing import NamedTuple, assert_never


@dataclass
class Circle:
    r: float


@dataclass
class Rect:
    w: float
    h: float


@dataclass(frozen=True)
class Dot:
    x: int
    y: int


class Pair(NamedTuple):
    a: int
    b: str


class Color(Enum):
    RED = 1
    BLUE = 2


def area(s: Circle | Rect) -> float:
    match s:
        case Circle(r):
            return 3 * r * r
        case Rect(w, h):
            return w * h
        case _:
            assert_never(s)


def keywords(s: Circle | Rect) -> str:
    match s:
        case Rect(h=height):
            return f"height {height}"
        case Circle(r=_) as c:
            return f"circle {c.r}"
        case _:
            assert_never(s)


def nested(s: Circle | Rect | None) -> str:
    match s:
        case Rect(1.0, h):
            return f"narrow {h}"
        case Rect(w, _) if w > 100:
            return "wide"
        case Rect(w, h=_):
            return f"rect {w}"
        case None:
            return "none"
        case Circle(0.0) | Circle(_):
            return "circle"
        case _:
            assert_never(s)


def values(v: Dot | Pair | int | str) -> str:
    match v:
        case Dot(x, y):
            return f"dot {x} {y}"
        case Pair(a, b):
            return f"pair {a} {b}"
        case int(n):
            return f"int {n}"
        case str():
            return "str " + v
        case _:
            assert_never(v)


def tests(v: Circle | Rect | None) -> int:
    if v is None:
        return 0
    if isinstance(v, Circle):
        return 1
    if isinstance(v, Rect):
        return 2
    assert_never(v)


def either(v: int | str | Circle) -> int:
    if isinstance(v, (int, str)):
        return 1
    elif isinstance(v, Circle):
        return 2
    else:
        assert_never(v)


def optional(n: int | None) -> int:
    if n is None:
        return -1
    elif isinstance(n, int):
        return n
    else:
        assert_never(n)


def colors(c: Color | Circle) -> str:
    match c:
        case Color():
            return c.name
        case Circle(r):
            return str(r)
        case _:
            assert_never(c)


class Box[T]:
    def __init__(self, x: T) -> None:
        self.x = x


def containers(v: list[int] | dict[str, int] | Box[int]) -> str:
    match v:
        case list():
            return f"list {len(v)}"
        case dict():
            return f"dict {len(v)}"
        case Box():
            return f"box {v.x}"
        case _:
            assert_never(v)


def object_first(a: Circle | None) -> int:
    match a:
        case Circle():
            return 1
        case None:
            return 0
        case _:
            assert_never(a)


def object_tested(a: Circle | None) -> int:
    if isinstance(a, Circle):
        return 1
    if a is None:
        return 0
    assert_never(a)


def number_tested(a: int | None) -> int:
    if isinstance(a, int):
        return 1
    if a is None:
        return 0
    assert_never(a)


class Holder:
    def __init__(self, held: Circle | Rect) -> None:
        self.held = held

    def text(self) -> str:
        match self.held:
            case Circle(r):
                return f"c{r}"
            case Rect(w, h):
                return f"r{w}{h}"
            case _:
                assert_never(self.held)

    def kind(self) -> int:
        if isinstance(self.held, Circle):
            return 1
        elif isinstance(self.held, Rect):
            return 2
        else:
            assert_never(self.held)


def main() -> None:
    c = Circle(2.0)
    r = Rect(3.0, 4.0)
    print(area(c), area(r), keywords(c), keywords(r))
    subjects: list[Circle | Rect | None] = [Rect(1.0, 7.0), Rect(200.0, 1.0), r, None, Circle(0.0), c]
    print([nested(s) for s in subjects])
    print(values(Dot(1, 2)), values(Pair(3, "p")), values(4), values("five"))
    print(containers([1, 2]), containers({"a": 1}), containers(Box(3)))
    print(tests(None), tests(c), tests(r), either(1), either("a"), either(c), optional(None), optional(5))
    print(object_first(c), object_first(None), object_tested(None), number_tested(3), number_tested(None))
    print(colors(Color.BLUE), colors(c), Holder(c).text(), Holder(r).text(), Holder(c).kind(), Holder(r).kind())


main()
