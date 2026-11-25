# error: 10:5: Point is frozen
from typing import NamedTuple

class Point(NamedTuple):
    x: int
    y: int

def main() -> None:
    p = Point(1, 2)
    p.x = 3
