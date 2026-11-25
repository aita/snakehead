"""NamedTuples (typing.NamedTuple, class syntax): value structs when every field is a value,
heap objects otherwise, immutable either way; a tuple too: indexed by a constant, unpacked
(in a for loop as well), len(), ==, tuple order, a dict key and set element, its repr, and
_replace(); defaults and methods; a field of a dataclass that is ordered and hashed by its
fields."""
from dataclasses import dataclass
from typing import NamedTuple


class Point(NamedTuple):
    x: int
    y: int = 0

    def norm1(self) -> int:
        return abs(self.x) + abs(self.y)


class Person(NamedTuple):
    name: str
    age: int
    tags: list[str]


class Grade(NamedTuple):
    subject: str
    score: int


@dataclass(frozen=True, order=True)
class Marked:
    at: Point
    rank: int = 0


def shift(p: Point, dx: int) -> Point:
    return p._replace(x=p.x + dx)


def main() -> None:
    p = Point(3, -4)
    q = Point(1)
    print(p, q, p.norm1(), q.y)
    print(p[0], p[1], p[-1], len(p))
    x, y = p
    print(x + y)
    print(p == Point(3, -4), p != q, p < q, q < p, p <= p, q >= p, p > q)
    print(shift(p, 2), p._replace(y=9))
    points = [Point(2, 1), Point(1, 5), Point(2, 0)]
    total = 0
    for a, b in points:
        total += a * b
    print(total, Grade("math", 3) < Grade("math", 4), Grade("art", 9) > Grade("math", 1))
    seen: set[Point] = {p, Point(3, -4), q}
    print(len(seen), Point(1, 0) in seen)
    best: dict[Grade, str] = {Grade("art", 9): "top"}
    best[Grade("art", 9)] = "still top"
    print(best)
    ann = Person("Ann", 31, ["a"])
    ann.tags.append("b")
    print(ann, ann[0], ann == Person("Ann", 31, ["a", "b"]))
    older = ann._replace(age=32)
    print(older.age, len(older.tags), older == ann)
    m = Marked(Point(1, 2), 1)
    print(m, m < Marked(Point(1, 3)), m >= Marked(Point(1, 2), 1), m == Marked(Point(1, 2), 1))
    marks: set[Marked] = {m, Marked(Point(1, 2), 1), Marked(q)}
    print(len(marks), Marked(Point(1, 0)) in marks)


if __name__ == "__main__":
    main()
