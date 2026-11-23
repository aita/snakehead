# error: 14:12: allocates a Vec object (it escapes: returned at line 14)
from dataclasses import dataclass

from snakehead import realtime


@dataclass
class Vec:
    x: float


@realtime
def make(x: float) -> Vec:
    return Vec(x)
