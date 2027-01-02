# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Ships."""

from enum import Enum

import moves


class Ship:
    def __init__(self, x):
        self.x = x
        self.parts = [Part(1), Part(2)]


class Part:
    def __init__(self, w):
        self.w = w


def new(x):
    s = Ship(x)
    moves.move(s, 1)
    return s


class Side(Enum):
    LEFT = 1
    RIGHT = 2


def side(n):
    return Side.LEFT if n else Side.RIGHT
