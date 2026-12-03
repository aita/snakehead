# expect: AttributeError: 'Shape' object has no attribute 'r'
"""getattr(x, "r") of an attribute only a subclass has, on an object that is not one: CPython's
AttributeError, a fault in Snakehead (its message names the object's type, from its descriptor)."""


class Shape:
    pass


class Circle(Shape):
    def __init__(self, r: float) -> None:
        self.r = r


def radius(s: Shape) -> float:
    r: float = getattr(s, "r")   # annotated: mypy --strict reads getattr() as Any
    return r


def main() -> None:
    print(radius(Circle(2.0)))
    print(radius(Shape()))


if __name__ == "__main__":
    main()
