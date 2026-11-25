# error: 9:26: a Point where a tuple[int, int] is expected is not supported: CPython keeps it a Point
from typing import NamedTuple

class Point(NamedTuple):
    x: int
    y: int

def main() -> None:
    t: tuple[int, int] = Point(1, 2)
    print(t)
