# SPDX-License-Identifier: MIT
"""Classes of a program that the modules it loads derive from (derive_app.py)."""
from __future__ import annotations

from abc import ABC, abstractmethod
from dataclasses import dataclass
from typing import Callable, ClassVar, Iterator, final

from derive_loose import Loose


class Shape:
    kind = "shape"
    sides: ClassVar[int] = 0

    def __init__(self, name: str, size: int = 1) -> None:
        self.name = name
        self.size = size

    def area(self) -> float:
        return self.size * 1.0

    def scaled(self, by: float) -> float:
        return self.area() * by

    def label(self, prefix: str = "a", *, end: str = ".") -> str:
        return f"{prefix} {self.name} of {self.area()}{end}"

    def parts(self, *sizes: int) -> list[int]:
        return [self.size, *sizes]

    @property
    def twice(self) -> float:
        return self.area() * 2

    @staticmethod
    def unit() -> str:
        return "cm"

    def __str__(self) -> str:
        return self.label("the")


class Square(Shape):
    kind = "square"
    sides: ClassVar[int] = 4

    def area(self) -> float:
        return float(self.size * self.size)


class Plugin:
    """No __init__, no text."""

    title = "plugin"

    def start(self) -> None:
        print("start", self.title)

    def run(self, x: int) -> int | None:
        return x + 1

    def other(self, p: Plugin) -> Plugin:
        return p


class Task(ABC):
    def __init__(self, n: int) -> None:
        self.n = n
        self.setup()

    def setup(self) -> None:
        pass

    @abstractmethod
    def step(self) -> int: ...

    @property
    @abstractmethod
    def done(self) -> bool: ...

    def all(self) -> int:
        total = 0
        while not self.done:
            total += self.step()
        return total


class AppError(Exception):
    def __init__(self, code: int) -> None:
        super().__init__(f"code {code}")
        self.code = code

    def text(self) -> str:
        return f"E{self.code}"


class PlainError(Exception):
    pass


@dataclass
class Item:
    key: str
    n: int = 0

    def total(self) -> int:
        return self.n * 2


class Table:
    def __init__(self, width: int) -> None:
        self.width = width

    def rows(self) -> Iterator[int]:
        yield self.width

    def names(self, *more: str, sep: str = ";") -> list[str]:
        return [sep.join(more), str(self.width)]

    def pick(self, key: str, default: str | None = None) -> str | None:
        return default

    def on(self, f: Callable[[int], int]) -> int:
        return f(self.width)


@final
class Closed:
    pass


@dataclass(frozen=True)
class Point:
    x: int
    y: int


shapes: list[Shape] = []


def add(s: Shape) -> None:
    shapes.append(s)


def show(s: Shape) -> str:
    return f"{s.label()} {s.label('the', end='!')} {s.scaled(2.0)} {s.twice} {s.kind} {s.sides} {s.parts(1, 2)} {s}"


def largest() -> Shape:
    return max(shapes, key=lambda s: s.area())


def work(p: Plugin, x: int) -> str:
    p.start()
    return f"{p.run(x)} {p.title} {p.other(p) is p}"


def finish(t: Task) -> int:
    return t.all()


def fail(e: Exception) -> str:
    try:
        raise e
    except AppError as x:
        return f"app {x.code} {x.text()} {x} {x!r}"
    except PlainError as x:
        return f"plain {x} {len(x.args)}"


def total(items: list[Item]) -> int:
    return sum(i.total() for i in items)


def made(make: Callable[[str], Shape]) -> str:
    return show(make("made"))


def label_of(s: Shape) -> str:
    return str(s.scaled(1.0))


def table(t: Table) -> str:
    return f"{list(t.rows())} {t.names('p', 'q')} {t.pick('k')} {t.on(lambda x: x + 1)}"


def loose(o: Loose) -> list[object]:
    return [o.both(7), o.size]


def kind_of(s: Shape) -> str:
    return s.kind
