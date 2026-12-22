# A class hierarchy: a base class's type is an object of it or of a class below it (a union
# of those classes), each field at the same place in each; a virtual call picks the method of
# the receiver's class.
# A subclass without an __init__ of its own inherits its base's; `Shape | None` is the union
# with None, narrowed by `is not None` to the classes.
class Shape:
    def __init__(self, name: str) -> None:
        self.name = name

    def area(self) -> int:
        return 0


class Rect(Shape):
    def __init__(self, w: int, h: int) -> None:
        super().__init__("rect")
        self.w = w
        self.h = h

    def area(self) -> int:
        return self.w * self.h


class Square(Rect):
    pass


def label(s: Shape) -> str:
    return s.name


def total(s: Shape) -> int:
    return s.area() + 1


def name_or(s: Shape | None) -> str:
    if s is None:
        return "-"
    return s.name


def main() -> None:
    r = Rect(2, 3)
    q = Square(4, 4)
    print(label(r), total(r), label(Shape("x")), label(q), q.w)
    print(name_or(None), name_or(q))


main()
