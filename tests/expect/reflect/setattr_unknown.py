# expect: AttributeError: 'Point' object has no attribute 'colour' (setattr() cannot add an attribute
# expect-line: 15
"""section 6: setattr() of a name the class does not have adds an attribute on CPython;
compiled code faults (attributes added outside __init__ are out: SPEC 3.4)."""


class Point:
    def __init__(self) -> None:
        self.x = 1


def main() -> None:
    p = Point()
    for name in ["x", "colour"]:
        setattr(p, name, 2)
        print(name, "set")


if __name__ == "__main__":
    main()
