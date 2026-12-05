"""Function values and overrides that make no cycle get no depth count (snakehead::recursion_guard):
a call of a function value runs the functions of its type (and only those), a method call the
method and its overrides (a guard is not added where there is no cycle)."""
from collections.abc import Callable


def inc(n: int) -> int:
    return n + 1


def shout(s: str) -> str:
    return s + "!"


def apply_int(f: Callable[[int], int], x: int) -> int:
    return f(x)


def apply_str(f: Callable[[str], str], x: str) -> str:
    return f(x)


def callback(n: int) -> int:
    # an int -> int function that calls apply_str: apply_str's value call runs str -> str functions only
    return len(apply_str(shout, "x")) + n


class Shape:
    def area(self) -> int:
        return 0


class Square(Shape):
    def __init__(self, side: int) -> None:
        self.side = side

    def area(self) -> int:
        return apply_int(inc, self.side) * self.side


class Circle(Shape):
    def area(self) -> int:
        return apply_int(callback, 3)


def total(shapes: list[Shape]) -> int:
    n = 0
    for s in shapes:
        n += s.area()
    return n


def main() -> None:
    print(apply_int(callback, 1), apply_str(shout, "a"))
    shapes: list[Shape] = [Square(2), Circle(), Shape()]
    print(total(shapes))


if __name__ == "__main__":
    main()
