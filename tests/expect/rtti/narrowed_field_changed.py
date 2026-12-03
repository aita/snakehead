# expect: TypeError: a field narrowed by isinstance() holds another type where it is read
"""A field narrowed by isinstance() to a subclass, changed by a call before it is read again:
Python's typing does not see the call, and CPython would read the other object; Snakehead reads a
narrowed field again through its descriptor (snakehead::narrowed_as), which faults."""


class Shape:
    pass


class Circle(Shape):
    def __init__(self, r: float) -> None:
        self.r = r


class Holder:
    def __init__(self, item: Shape) -> None:
        self.item = item

    def swap(self) -> None:
        self.item = Shape()


def main() -> None:
    h = Holder(Circle(2.0))
    if isinstance(h.item, Circle):
        h.swap()
        print(h.item.r)


if __name__ == "__main__":
    main()
