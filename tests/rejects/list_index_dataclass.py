# error: 11:12: list[P].index() with 1 argument(s) is not supported yet
from dataclasses import dataclass


@dataclass
class P:
    x: int


def f(ps: list[P]) -> int:
    return ps.index(P(1))
