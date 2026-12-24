# error: 16:12: == on Bag is not supported yet: a field's type cannot be compared as CPython does
from dataclasses import dataclass
from enum import IntEnum


class Level(IntEnum):
    LOW = 1


@dataclass
class Bag:
    items: int | Level


def f(a: Bag, b: Bag) -> bool:
    return a == b
