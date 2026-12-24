# SPDX-License-Identifier: MIT
from dataclasses import dataclass
from enum import Enum, IntEnum, StrEnum
from typing import Any


class Color(Enum):
    """A colour."""

    RED = 1
    BLUE = 2
    ROT = 1

    def shout(self) -> str:
        return self.name + "!"

    def mix(self, other: "Color", times: int = 1) -> "Color":
        return other if times > 1 else self

    @property
    def low(self) -> str:
        return self.name.lower()

    @staticmethod
    def first() -> "Color":
        return Color.RED


class Level(IntEnum):
    LOW = 1
    HIGH = 5


class Tag(StrEnum):
    A = "a"
    B = "bee"


class Own(Enum):
    X = "x"
    Y = "y"

    def __str__(self) -> str:
        return "own " + self.value


@dataclass
class Box:
    color: Color
    level: Level = Level.LOW
    maybe: Color | None = None

    def paint(self, c: Color) -> Color:
        old = self.color
        self.color = c
        return old


def all_colors() -> list[Color]:
    return [Color.BLUE, Color.RED]


def pair() -> tuple[Color, int]:
    return (Color.BLUE, 3)


def count(cs: list[Color]) -> int:
    return len([c for c in cs if c.value == 1])


def opt(c: Color | None) -> Color | None:
    return Color.BLUE if c == Color.RED else None


def level(n: Level) -> int:
    return n + 1


def tag(t: Tag) -> str:
    return t + "?"


def text(s: str) -> str:
    return s + "."


def is_color(x: Any) -> bool:
    return isinstance(x, Color)


def back(x: Any) -> str:
    if isinstance(x, Color):
        return "color " + x.name + " " + str(x is Color.RED)
    return "other"


def held() -> dict[str, Any]:
    return {}


def apply(d: dict[str, Any]) -> str:
    v = d["c"]
    return "yes" if isinstance(v, Color) and v is Color.BLUE else "no"
