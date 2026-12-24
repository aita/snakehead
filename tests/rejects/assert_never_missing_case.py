# error: 24:26: assert_never() of a value that may still be C | R | None (it must have no value left: test each one before)
from dataclasses import dataclass
from typing import assert_never


@dataclass
class C:
    r: float


@dataclass
class R:
    w: float
    h: float


def f(s: C | R | None) -> int:
    match s:
        case C(r):
            return 1
        case R(w, h):
            return 2
        case _:
            assert_never(s)
