# A method of a Protocol's value, and of a parameter typed as one, as a value.
from typing import Protocol


class Shape(Protocol):
    def area(self) -> int: ...


class Sq:
    def __init__(self, n: int) -> None:
        self.n = n

    def area(self) -> int:
        return self.n * self.n


def main() -> None:
    one: Shape = Sq(3)
    g = one.area
    print(g())


main()
def area_of(s: Shape) -> int:
    g = s.area
    return g()


print(area_of(Sq(4)))
one: Shape = Sq(5)
g = one.area
print(g())
