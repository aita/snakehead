"""A module in a package, with __all__."""
from abc import ABC, abstractmethod
from dataclasses import dataclass
from typing import NamedTuple

from kit.hidden import Mark, secret

__all__ = ["Grid", "Point", "Shape", "Square", "Trouble", "_odd_name", "level", "many", "mark", "open_all", "raises"]
LEVELS = {"low": 1, "high": 3}


class Point(NamedTuple):
    x: int
    y: int = 2


@dataclass(frozen=True)
class Grid:
    w: int
    h: float = 1.0

    def area(self) -> float:
        return self.w * self.h


class Trouble(Exception):
    def __init__(self, code: int) -> None:
        super().__init__(f"trouble {code}")
        self.code = code


class Shape(ABC):
    def __init__(self) -> None:
        self.tags: list[str] = []

    @abstractmethod
    def area(self) -> float: ...

    def tag(self, *names: str) -> list[str]:
        self.tags.extend(list(names))
        return self.tags


class Square(Shape):
    def __init__(self, side: float) -> None:
        super().__init__()
        self.side = side

    def area(self) -> float:
        return self.side ** 2

    @staticmethod
    def unit() -> "Square":
        return Square(1.0)

    @classmethod
    def sized(cls, n: int) -> "Square":
        return Square(float(n))


def _odd_name() -> str:
    return "listed in __all__"


def unlisted() -> int:
    return 0


def level(name: str) -> int:
    return LEVELS[name] * secret()


def raises(code: int) -> None:
    raise Trouble(code)


def open_all(boxes: dict[str, list[int]], extra: tuple[int, str] | None = None, *, by: int = 1) -> dict[str, int]:
    r = {k: sum(v) * by for k, v in boxes.items()}
    if extra is not None:
        r[extra[1]] = extra[0]
    return r


def mark() -> Mark:
    return Mark()


def many(a: int, b: int, c: int, d: int, e: int, f: int, g: int, h: int, i: int, j: int, k: int, m: int, n: int, o: int, p: int, q: int, r: int) -> int:
    return a + r
