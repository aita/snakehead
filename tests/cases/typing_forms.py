"""NamedTuple and TypedDict made by a call, a TypedDict below others, and parameters of typing's Supports types."""
from __future__ import annotations

from typing import NamedTuple, NotRequired, SupportsAbs, SupportsFloat, SupportsIndex, SupportsInt, TypedDict

Point = NamedTuple("Point", [("x", int), ("y", "float")])
Empty = NamedTuple("Empty", [])
Movie = TypedDict("Movie", {"title": str, "year": int})
Partial = TypedDict("Partial", {"name": str, "size": int}, total=False)


class Base(TypedDict):
    """The keys all of them have."""

    id: int
    tag: NotRequired[str]


class More(Base, total=False):
    note: str
    at: Point


class Most(More):
    last: bool


class Both(Movie, Partial):
    rate: float


def whole(x: SupportsInt) -> int:
    return int(x)


def ratio(a: SupportsFloat, b: SupportsFloat) -> float:
    return float(a) / float(b)


def item(xs: list[str], i: SupportsIndex) -> str:
    return xs[i]


def size(x: SupportsAbs[int], y: SupportsAbs[float]) -> float:
    return abs(x) + abs(y)


class Scale:
    def __init__(self, by: float) -> None:
        self.by = by

    def of(self, x: SupportsInt, *, times: int = 1) -> float:
        return self.by * int(x) * times


def show(m: More) -> str:
    return f"{m['id']} {m.get('note')} {'at' in m} {len(m)}"


def main() -> None:
    p = Point(3, 0.5)
    print(p, p.x, p.y, p == Point(3, 0.5), Point(y=1.5, x=2), Empty())
    movie: Movie = {"title": "Alien", "year": 1979}
    part: Partial = {"size": 3}
    print(movie, movie["year"], part, part.get("name"), "name" in part)
    more: More = {"id": 1, "note": "n"}
    print(more, show(more), show({"id": 2, "at": p, "tag": "t"}))
    most: Most = {"last": True, "id": 4}
    print(most, most["last"])
    both: Both = {"title": "Aliens", "year": 1986, "rate": 8.5}
    both["size"] = 9
    print(both)
    print(whole(2.75), whole(-3), ratio(3, 2), ratio(1.5, 0.5), ratio(1, 4.0))
    print(item(["a", "b"], 1), size(-3, -2.5), Scale(2.0).of(3.9), Scale(0.5).of(4, times=3))
    try:
        print(ratio(1, 0.0))
    except ZeroDivisionError as e:
        print(e)


main()
