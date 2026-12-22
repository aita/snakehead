# A class hierarchy: a base class's type is an object of it or of a class below it (a union
# of those classes), each field at the same place in each; a virtual call stays an opaque part.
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


def label(s: Shape) -> str:
    return s.name


def total(s: Shape) -> int:
    return s.area() + 1


def main() -> None:
    r = Rect(2, 3)
    print(label(r), total(r), label(Shape("x")))


main()
