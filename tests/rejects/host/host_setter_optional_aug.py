# error: 6:5: an augmented assignment to a host property holding a float | None is not supported yet
from shapes import Point


def main(p: Point) -> None:
    p.limit += 1.0
