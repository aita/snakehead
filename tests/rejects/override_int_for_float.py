# error: 8:5: size overrides Shape.size, which gives a float, with one that gives an int
class Shape:
    def size(self) -> float:
        return 0.5


class Square(Shape):
    def size(self) -> int:
        return 4
