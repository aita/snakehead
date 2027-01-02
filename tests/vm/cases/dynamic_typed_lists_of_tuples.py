# snakehead: mode=python
# SPDX-License-Identifier: MIT
"""A list that typed code makes of tuples of any length, given to dynamic code: its tuples are tuples there."""
import struct
from collections.abc import Iterator
from enum import Enum
from typing import Any


class Colour(Enum):
    RED = 1


def anys(n) -> Iterator[tuple[Any, ...]]:
    for i in range(n):
        yield (i, "x")


def flags(n) -> Iterator[tuple[bool, ...]]:
    for i in range(n):
        yield (i == 1, True)


def floats(n) -> Iterator[tuple[tuple[float, ...], ...]]:
    for i in range(n):
        yield ((i + 0.5,), ())


def pairs(n) -> Iterator[tuple[tuple[int, str], ...]]:
    for i in range(n):
        yield ((i, "a"), (-i, "b"))


def colours(n) -> Iterator[tuple[Colour, ...]]:
    for _ in range(n):
        yield (Colour.RED,)


def unpacked(fmt):
    return list(struct.iter_unpack(fmt, b"12345678"))


def forms(n):
    yield list(anys(n)), list(flags(n)), list(floats(n)), list(pairs(n)), list(colours(n))
    yield list(anys(n))[:1], list(flags(n))[-1:], list(floats(n)) + list(floats(1)), list(pairs(n)) * 2
    yield {"k": list(anys(n))}, [list(flags(n))], (list(floats(n)), 1), {n: list(pairs(n))}
    yield list(anys(n)) or 1, list(flags(n)) or 1, list(floats(n)) or 1, list(pairs(n)) or 1, list(colours(n)) or 1
    yield list(reversed(list(anys(n)))), list(iter(list(pairs(n)))), sorted(flags(n)), [*floats(n)]
    yield iter(list(flags(n))).__next__(), iter(list(pairs(n))).__next__(), iter(list(colours(n))).__next__()


for f in ("<i", "<h", "<2h", "<bxh", "4s"):
    print(unpacked(f), type(unpacked(f)[0]))
for row in forms(2):
    for value in row:
        print(value, type(value))
        if isinstance(value, list):
            print(type(value[0]), value[0] in value, len(value), hash(str(value[0])) == hash(str(value[0])))
            value.append(None)
            print(value)
