# SPDX-License-Identifier: MIT
# snakehead: mode=python
# An Enum's member of dynamic code in a log record: its class and name, whatever its __str__ and __repr__ give.
import sys
from enum import Enum, IntEnum, StrEnum

from snakehead import log


class Color(Enum):
    RED = 1
    BLUE = "b"


class Level(IntEnum):
    LOW = 1


class Kind(StrEnum):
    A = "a:b"


class Own(Enum):
    X = 1

    def __repr__(self):
        return "own"

    def __str__(self):
        return "text"


def same(x):
    return x


def main():
    same(1)
    log.configure(sink=log.Text(sys.stdout, time=False))
    log.info("enums", a=Color.RED, b=same(Color.BLUE), c=Level.LOW, d=same(Kind.A), e=same(Own.X))
    log.info("held", xs=[same(Color.RED), 1], d={"k": same(Own.X)}, t=(same(Level.LOW),))


main()
