"""Structural types, grouped: a Protocol parameter and Protocol values (static and erased);
a NamedTuple (indexing, unpacking, order, dict key, _replace); a TypedDict (total=,
Required/NotRequired, get/in/len/del/==); a Literal narrowed with assert_never; and
@overload functions returning a union member or None."""
from typing import Literal, NamedTuple, NotRequired, Protocol, Required, TypedDict, assert_never, overload


class Shape(Protocol):
    name: str

    def area(self) -> float: ...


class Square:
    def __init__(self, side: float) -> None:
        self.name = "square"
        self.side = side

    def area(self) -> float:
        return self.side * self.side


class Circle:
    def __init__(self, r: float) -> None:
        self.name = "circle"
        self.r = r

    def area(self) -> float:
        return 3.0 * self.r * self.r


def describe(s: Shape) -> str:
    return s.name + "=" + str(s.area())


class Point(NamedTuple):
    x: int
    y: int = 0

    def norm1(self) -> int:
        return abs(self.x) + abs(self.y)


class Movie(TypedDict):
    title: str
    year: NotRequired[int]


class Options(TypedDict, total=False):
    verbose: bool
    name: Required[str]


Mode = Literal["fast", "slow"]


def speed(m: Mode) -> int:
    if m == "fast":
        return 10
    elif m == "slow":
        return 1
    else:
        assert_never(m)


@overload
def double(x: int) -> int: ...
@overload
def double(x: str) -> str: ...
def double(x: int | str) -> int | str:
    if isinstance(x, int):
        return x * 2
    return x + x


@overload
def find(k: int) -> str: ...
@overload
def find(k: int, missing_ok: bool) -> str | None: ...
def find(k: int, missing_ok: bool = False) -> str | None:
    if k > 0:
        return "v" + str(k)
    if missing_ok:
        return None
    return "none"


def main() -> None:
    print(describe(Square(3.0)), describe(Circle(2.0)))
    shapes: list[Shape] = [Square(2.0), Circle(1.0)]
    print([describe(s) for s in shapes])

    p = Point(1, 2)
    print(p, p[0], p[-1], p.norm1(), p == Point(1, 2), Point(1) < Point(1, 1))
    print(p._replace(y=9))
    seen = {p: "a"}
    print(seen[Point(1, 2)])

    m: Movie = {"title": "T"}
    print(m, "year" in m, m.get("year"), m.get("year", 0))
    m["year"] = 2020
    print(m, len(m), m["year"])
    o: Options = {"name": "n"}
    o["verbose"] = True
    print(o, "verbose" in o)
    del o["verbose"]
    print(o)
    print(m == {"title": "T", "year": 2020})

    print(speed("fast"), speed("slow"))
    print(double(4), double("ab"))
    print(find(1), find(-1, True), find(-1))

    v: Literal[1, 2] = 2
    if v == 1:
        print("one")
    elif v == 2:
        print("two")


main()
