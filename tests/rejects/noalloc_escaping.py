# error: 14:12: allocates a Vec object (it escapes: returned at line 14)
from dataclasses import dataclass

from snakehead.pragma import noalloc


@dataclass
class Vec:
    x: float


@noalloc
def make(x: float) -> Vec:
    return Vec(x)
