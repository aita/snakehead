# error: 8:9: zoom is a property of the host class Point: a field of a subclass cannot hide it
from shapes import Point


class Lens(Point):
    def __init__(self) -> None:
        super().__init__()
        self.zoom: float = 2.0
