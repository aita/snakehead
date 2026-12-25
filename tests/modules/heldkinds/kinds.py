# SPDX-License-Identifier: MIT
"""Lists of Enum members, of values, of unions and of what may be None, which dynamic code reads and changes."""

from dataclasses import dataclass
from enum import Enum


class Color(Enum):
    RED = 1
    BLUE = 2


@dataclass(frozen=True)
class P:
    x: int
    y: int


class H:
    def __init__(self) -> None:
        self.colors: list[Color] = [Color.RED]
        self.points: list[P] = [P(1, 2)]
        self.mixed: list[int | str] = [1, "a"]
        self.maybe: list[int] | None = [1]
        self.none: list[int] | None = None
        self.opts: list[int | None] = [1, None]
        self.deep: list[list[int] | str] = [[1], "z"]
        self.byt: list[bytes] = [b"a"]
        self.tup: tuple[list[int], list[Color]] = ([1], [Color.BLUE])

    def texts(self) -> str:
        return f"{self.colors} {self.points} {self.mixed} {self.maybe} {self.none} {self.opts} {self.byt} {self.deep} {self.tup}"
