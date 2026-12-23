"""Subclasses of a class of a module checked before this one: type(self)(...) there makes them."""

from shapes import Shape, twice


class Square(Shape):
    def side(self) -> int:
        return self.n


class Named(Shape):
    def __init__(self, n: int, name: str = "x") -> None:
        super().__init__(n)
        self.name = name


print(
    Square(3).copy().side(), Square(3).grown(2).side(), type(twice(Square(4))).__name__
)
print(Named(1, "a").copy().name, type(twice(Named(2))).__name__)
