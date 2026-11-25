# error: 9:14: a NamedTuple is indexed by a constant int (each field has its own type)
from typing import NamedTuple

class Point(NamedTuple):
    x: int
    y: int

def get(p: Point, i: int) -> int:
    return p[i]
