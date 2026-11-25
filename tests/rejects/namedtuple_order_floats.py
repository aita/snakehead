# error: 9:12: ordering Vec is supported when its fields are ints, strs or bools yet
from typing import NamedTuple

class Vec(NamedTuple):
    x: float
    y: float

def less(a: Vec, b: Vec) -> bool:
    return a < b
