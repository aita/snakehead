"""The runtime half of the cycle: b imports a, whose import of b is for types only."""
import tcheck_a
from tcheck_shapes import Shape

print("b top")


class B(Shape):
    def __init__(self, n: int) -> None:
        super().__init__(n)
        self.n = n

    def text(self) -> str:
        return tcheck_a.describe(self) + " " + str(self.n)
