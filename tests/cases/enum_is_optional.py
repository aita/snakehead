# SPDX-License-Identifier: MIT
"""`is` between an Enum's member and a member or None."""
from enum import Enum, IntEnum


class Way(Enum):
    LEFT = 1
    RIGHT = 2


class Size(IntEnum):
    SMALL = 0
    BIG = 1


def ways(a: Way | None, b: Way, c: Way | None) -> None:
    print(a is b, b is a, a is not b, a is c, a is not c)


def sizes(a: Size | None, b: Size) -> None:
    print(a is b, b is not a, a is Size.SMALL)


class Edge:
    def __init__(self) -> None:
        self.way: Way | None = None

    def turn(self) -> None:
        self.way = Way.LEFT if self.way is Way.RIGHT else Way.RIGHT


ways(None, Way.LEFT, None)
ways(Way.LEFT, Way.LEFT, None)
ways(Way.RIGHT, Way.LEFT, Way.RIGHT)
sizes(None, Size.SMALL)
sizes(Size.SMALL, Size.SMALL)
e = Edge()
for _ in range(3):
    print(e.way, e.way is Way.RIGHT, Way.LEFT is not e.way)
    e.turn()
