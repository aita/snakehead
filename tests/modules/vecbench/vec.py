"""A small class whose methods another module calls in a loop (tests/modules/vecbench)."""


class Vec:
    def __init__(self, x: float, y: float) -> None:
        self.x = x
        self.y = y

    def getx(self) -> float:
        return self.x

    def dot(self, other: "Vec") -> float:
        return self.x * other.x + self.y * other.y
