"""The base class, defined before the import of shapes_b, whose class derives from it while
this module is still initialising; a variable that shapes_b's function reads when called."""
print("shapes_a: start")


class Shape:
    def area(self) -> int:
        return 0


import shapes_b  # noqa: E402  (after Shape: shapes_b's top derives from it)

registry: list[Shape] = []
count = 0


def make_square(n: int) -> shapes_b.Square:
    global count
    count += 1
    s = shapes_b.Square(n)
    registry.append(s)
    return s


def describe(s: Shape) -> str:
    return shapes_b.label(s) + " of area " + str(s.area())


def total_area() -> int:
    total = 0
    for s in registry:
        total += s.area()
    return total


print("shapes_a: end")
