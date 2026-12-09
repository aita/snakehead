"""What mypy accepts and the checker rejected: a list literal of sibling objects, a
function with default values as a Callable of fewer parameters (also the `def f(i=i)` loop
idiom), str.join of a str, a conditional expression of a float and an int, an overload with a
parameter of type None; and what clang warned of in the generated C++ (a try whose except and
else clauses both return; a comparison of two Enum members)."""
import sys
from enum import Enum
from typing import Callable, overload


class Shape:
    def area(self) -> float:
        return 0.0


class Square(Shape):
    def area(self) -> float:
        return 4.0


class Circle(Shape):
    def area(self) -> float:
        return 3.0


def scaled(k: int = 3) -> int:
    return k * 2


def add(a: int, b: int = 10) -> int:
    return a + b


@overload
def bump(x: None) -> None: ...
@overload
def bump(x: int) -> int: ...
def bump(x: int | None) -> int | None:
    if x is None:
        return None
    return x + 1


class Color(Enum):
    RED = 1
    GREEN = 2


def parse(s: str) -> int:
    try:
        v = int(s)
    except ValueError:
        return -1
    else:
        return v


def makers() -> list[Callable[[], int]]:
    fs: list[Callable[[], int]] = []
    for i in range(3):
        def get(i: int = i) -> int:
            return i
        fs.append(get)
    return fs


# a lambda of the module's top reading the loop variable (its cell was never made: a crash)
late: list[Callable[[], int]] = []
for n in range(3):
    late.append(lambda: n * 10)

shapes = [Square(), Circle(), Square()]
print([s.area() for s in shapes])
maybe = [Square(), None, Circle()]
print(len(maybe), maybe[1] is None)
none_first = [None, Square()]
print(len(none_first), none_first[0] is None)
mixed = [1, 2.5, 3]
print(sum(mixed, 0.0), mixed[1])
g: Callable[[], int] = scaled
h: Callable[[int], int] = add
print(g(), h(1), [f() for f in makers()])
print([f() for f in late])
print(" ".join("abc"), "-".join("xyz"[1:]))
c = len(sys.argv) > 5
x = 1.5 if c else 2
y = 2 if not c else 1.5
print(x + 0.5, y + 0.5)
bump(None)
print(bump(3))
print(parse("3"), parse("x"))
print(Color.RED == Color.RED, Color.GREEN is Color.GREEN, Color.RED != Color.RED)
