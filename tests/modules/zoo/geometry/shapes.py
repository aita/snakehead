"""Classes other modules use and subclass; a relative import of a sibling module."""
from .vec import Vec, dot as dot


class Shape:
    def __init__(self, name: str, at: Vec) -> None:
        self.name = name
        self.at = at

    def area(self) -> float:
        return 0.0

    def describe(self) -> str:
        return f"{self.name} at ({self.at.x}, {self.at.y}) area {self.area():.2f}"


class Square(Shape):
    def __init__(self, at: Vec, side: float) -> None:
        super().__init__("square", at)
        self.side = side

    def area(self) -> float:
        return self.side * self.side


def total_area(shapes: list[Shape]) -> float:
    total = 0.0
    for s in shapes:
        total += s.area()
    return total


def spread(shapes: list[Shape]) -> float:
    """The largest dot product of two positions."""
    best = 0.0
    for a in shapes:
        for b in shapes:
            best = max(best, dot(a.at, b.at))
    return best
