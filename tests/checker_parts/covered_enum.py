# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""For tests/checker_replay_test.py: matches over the members of an Enum of dynamic code, whose subject's hint names it."""
import enum
from enum import Enum


class Color(Enum):
    RED = 1
    BLUE = 2
    CRIMSON = 1


class Side(enum.IntEnum):
    LEFT = 0
    RIGHT = 1


def every(c: Color):
    match c:
        case Color.RED:
            return "red"
        case Color.BLUE:
            return "blue"


def by_another_name(c: Color):
    match c:
        case Color.CRIMSON | Color.BLUE as d:
            return d.name


def one_left(c: Color):
    match c:
        case Color.RED:
            return "red"


def under_a_guard(c: Color, n):
    match c:
        case Color.RED:
            return "red"
        case Color.BLUE if n > 1:
            return "blue"
    return "no"


def the_rest(c: Color):
    match c:
        case Color.RED:
            return "red"
        case Color.BLUE:
            return "blue"
        case _:
            return "other"


def of_another(c: Color, s: Side):
    match s:
        case Side.LEFT:
            return "left"
        case Color.RED | Color.BLUE:
            return "a color"
        case Side.RIGHT:
            return "right"


def unhinted(c):
    match c:
        case Color.RED:
            return "red"
        case Color.BLUE:
            return "blue"


for c in Color:
    print(every(c), by_another_name(c), one_left(c), under_a_guard(c, 1), the_rest(c), unhinted(c))
print(of_another(Color.RED, Side.LEFT), of_another(Color.RED, Side.RIGHT))
