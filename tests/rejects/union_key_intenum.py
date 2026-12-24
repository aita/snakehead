# error: 9:15: dict keys must be int, float, str, bool, an Enum, a fixed-width number, a tuple of those, a frozenset, an object by its __hash__ or its identity, or a union of int, str, bool, None, plain Enums and frozen dataclasses, or of classes that share a base's __eq__ yet
from enum import IntEnum


class Level(IntEnum):
    LOW = 1


def f(d: dict[int | Level, str]) -> None:
    pass
