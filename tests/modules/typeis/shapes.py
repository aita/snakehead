# SPDX-License-Identifier: MIT
import typing as t


class Square:
    def __init__(self, side: int) -> None:
        self.side = side


class Round:
    def __init__(self, r: int) -> None:
        self.r = r


def is_square(x: object) -> t.TypeIs[Square]:
    return isinstance(x, Square)


def is_small(x: Square | Round) -> t.TypeIs[Square]:
    return isinstance(x, Square) and x.side < 9


def made(k: int) -> Square | Round:
    return Square(k) if k % 2 else Round(k)
