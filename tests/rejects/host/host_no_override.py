# error: 6:5: Point.norm2 cannot be overridden in a compiled program: the host computes it its own way
from shapes import Point


class Walker(Point):
    def norm2(self) -> float:
        return 0.0
