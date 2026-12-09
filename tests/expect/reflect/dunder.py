# expect: TypeError: cannot answer for '__xy__': a dunder name is not looked up by name (SPEC.md 4.3)
# expect-line: 17
"""SPEC.md 4.3 row 15: a dunder name read by name (an attribute of object, or of the class, on
CPython) raises a TypeError of Snakehead's own in compiled code, where CPython answers (False
here); never AttributeError, which hasattr() never raises (review). `__dict__` of a closed
class is answered from its table: there unless the class is a slots=True dataclass."""


class Point:
    def __init__(self) -> None:
        self.x = 1


def main() -> None:
    p = Point()
    print(hasattr(p, "__di" + "ct__"))
    print(hasattr(p, "__x" + "y__"))


if __name__ == "__main__":
    main()
