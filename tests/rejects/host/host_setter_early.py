# error: 8:27: self is used before every field is assigned
from shapes import Point


class Lens(Point):
    def __init__(self) -> None:
        self.wide = 1.0
        self.zoom = 2.0 * self.zoom
        super().__init__()
