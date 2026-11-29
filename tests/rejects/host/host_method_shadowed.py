# error: 8:9: norm2 is a method of the host class Point: a field of a subclass cannot hide it
from shapes import Point


class Walker(Point):
    def __init__(self) -> None:
        super().__init__()
        self.norm2: float = 0.0
