"""A generator that yields inside a loop over an Enum's members."""
from collections.abc import Iterator
from enum import Enum, Flag, IntEnum


class Color(Enum):
    RED = 1
    BLUE = 2


class Level(IntEnum):
    LOW = 1
    HIGH = 2


class Perm(Flag):
    R = 1
    W = 2


def names() -> Iterator[str]:
    try:
        for c in Color:
            yield c.name
    finally:
        print("done")


def pairs() -> Iterator[tuple[Color, int]]:
    for c in Color:
        for level in Level:
            yield (c, level + c.value)


def perms() -> Iterator[Perm]:
    for p in Perm:
        yield p
    for p in Perm.R | Perm.W:
        yield ~p


print(list(names()), list(pairs()), list(perms()))
for i, (c, n) in enumerate(pairs()):
    print(i, c, n)
