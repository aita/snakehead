# expect: TypeError: the dunder name '__dict__' is not read or written by name in compiled code
# expect-line: 15
"""R12, section 6: a dunder name read by name (an attribute of object, or of the class, on
CPython) faults."""


class Point:
    def __init__(self) -> None:
        self.x = 1


def main() -> None:
    p = Point()
    name = "__di" + "ct__"
    print(hasattr(p, name))


if __name__ == "__main__":
    main()
