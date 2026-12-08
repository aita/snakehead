# expect: AttributeError: 'Point' object has no attribute '__dict__'
# expect-line: 15
"""SPEC.md 4.3 row 15: a dunder name read by name (an attribute of object, or of the class, on
CPython) raises AttributeError in compiled code, where CPython answers."""


class Point:
    def __init__(self) -> None:
        self.x = 1


def main() -> None:
    p = Point()
    name = "__di" + "ct__"
    print(hasattr(p, name))


if __name__ == "__main__":
    main()
