"""A subclass of shapes_a's class, made while shapes_a is partly initialised (Shape is bound
by then), and a function reading shapes_a's variable when it is called."""
from shapes_a import Shape
import shapes_a

print("shapes_b: start")


class Square(Shape):
    def __init__(self, side: int) -> None:
        self.side = side

    def area(self) -> int:
        return self.side * self.side


def label(s: Shape) -> str:
    return "shape #" + str(shapes_a.count)


print("shapes_b: end")
