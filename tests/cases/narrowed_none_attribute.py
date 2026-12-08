"""SPEC.md 4.3 rows 10 and 11: a field narrowed by isinstance() to a subclass that a call set to
None, then read for an attribute or stored through: CPython's AttributeError, with its message,
catchable (another object there would be row 10's TypeError, tests/expect/rtti)."""


class Shape:
    pass


class Circle(Shape):
    def __init__(self, r: float) -> None:
        self.r = r


class Holder:
    def __init__(self) -> None:
        self.item: Shape | None = Circle(2.0)

    def clear(self) -> None:
        self.item = None


def main() -> None:
    h = Holder()
    if isinstance(h.item, Circle):
        print(h.item.r)
        h.clear()
        try:
            print(h.item.r)
        except AttributeError as e:
            print("AttributeError:", e)
    h.item = Circle(3.0)
    if isinstance(h.item, Circle):
        h.clear()
        try:
            h.item.r = 1.0
        except AttributeError as e:
            print("AttributeError:", e)


if __name__ == "__main__":
    main()
