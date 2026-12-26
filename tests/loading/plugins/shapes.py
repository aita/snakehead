"""More of the language in a module that is loaded: classes, generators, closures, keywords, the program's own classes."""
from __future__ import annotations

import api
from api import Point, total
from dataclasses import dataclass, field
from enum import Enum
from typing import Any, Callable, Generator, Iterator


class Kind(Enum):
    ROUND = 1
    FLAT = 2


@dataclass
class Shape:
    name: str
    sides: int = 4
    tags: list[str] = field(default_factory=list)

    @property
    def label(self) -> str:
        return f"{self.name}/{self.sides}"

    def __lt__(self, other: Shape) -> bool:
        return self.sides < other.sides


class Square(Shape):
    def __init__(self, size: float) -> None:
        super().__init__("square", 4)
        self.size = size

    def area(self) -> float:
        return self.size ** 2

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Square) and self.size == other.size


def up_to(n: int) -> Iterator[int]:
    i = 0
    while i < n:
        got = yield i
        i += got or 1


def delegated(n: int) -> Generator[int, None, str]:
    yield from up_to(n)
    return "done"


def handed(n: int, out: list[Any]) -> Iterator[int]:
    out.append((yield from delegated(n)))


def adder(n: int) -> Callable[..., int]:
    seen = 0

    def add(*xs: int, scale: int = 1, **more: Any) -> int:
        nonlocal seen
        seen += 1
        return sum(xs) * scale + n + len(more) + seen

    return add


def first[T](xs: list[T]) -> T:
    return xs[0]


def everything(x: int) -> str:
    out: list[Any] = []
    shapes = sorted([Shape("a"), Shape("b", 3), Square(2)])
    out.append([s.label for s in shapes])
    out.append(Square(2) == Square(2) and Square(2) != Square(3))
    g = up_to(6)
    out.append([next(g), g.send(2), *g])
    out.append(list(handed(2, out)))
    f = adder(x)
    out.append((f(1, 2), f(1, scale=3, other=4)))
    out.append(Kind(1).name + Kind.FLAT.name)
    p = Point(1, y=2.0)
    p.x += 4
    out.append((p.x, p.y, api.SCALE, total([1, 2, 3])))
    out.append({k: v for k, v in zip("ab", range(2))})
    try:
        total("no")
    except TypeError as e:
        out.append(type(e).__name__)
    match [x, "y"]:
        case [int(n), str(s)] if n > 2:
            out.append(f"{s}{n:>4}|{x / 2:.2f}")
    out.append(first([x]) if x else None)
    return repr(out)


class Tagged:
    def __init__(self, tag):
        self.tag = tag

    def each(self, *items):
        for x in items:
            yield f"{self.tag}{x}"


def tagged(t, *items):
    for x in t.each(*items):
        yield x, len(items)


def register(app: Any) -> int:
    print(list(Tagged("t").each(1, "b", 2.5)), next(Tagged("u").each(3)), list(tagged(Tagged("v"), 1, None)))
    return app.add("shapes", everything)


class Walk:
    """What it calls and reads, its classes below have (it has not, which is no error of the module's)."""

    def run(self, xs):
        self.start(count=len(xs))
        return [getattr(self, "visit_" + x, self.other)(x) for x in xs], self.width * 2


class Print(Walk):
    width = 4

    def start(self, count):
        print("start", count)

    def visit_a(self, x):
        return x.upper()

    def other(self, x):
        return "?" + x


print(Print().run(["a", "b"]))
try:
    Walk().run([])
except AttributeError as e:
    print(e)
