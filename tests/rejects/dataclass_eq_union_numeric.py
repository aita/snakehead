# error: 16:11: == on P is not supported yet: a field's type cannot be compared as CPython does
from dataclasses import dataclass
from enum import IntEnum


class Level(IntEnum):
    LOW = 1


@dataclass
class P:
    v: int | Level


def main() -> None:
    print(P(1) == P(Level.LOW))
