# error: 24:26: assert_never() of a value that may still be R (it must have no value left: test each one before)
from dataclasses import dataclass
from typing import assert_never


@dataclass
class C:
    r: float


@dataclass
class R:
    w: float
    h: float


def f(s: C | R) -> int:
    match s:
        case C(r):
            return 1
        case R(1.0, h):
            return 2
        case _:
            assert_never(s)
