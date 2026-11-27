# expect: AttributeError: 'Point' object has no attribute 'z'
# expect-line: 16
# expect-cpython: AttributeError
"""4.3: getattr() without a default of a name a closed class does not have: CPython's
AttributeError, the same fault in compiled code, at the same line."""


class Point:
    def __init__(self) -> None:
        self.x = 1


def main() -> None:
    p = Point()
    for name in ["x", "z"]:
        v = getattr(p, name)
        print(name, v is None)


if __name__ == "__main__":
    main()
