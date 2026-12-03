# expect: NotImplementedError
# expect-not: NotImplementedError:
# expect-line: 11
# expect-cpython: NotImplementedError
"""raise of a fault's type without a message (a bare name, or a call with no argument): CPython
prints the type alone, without a colon, and so does Snakehead."""


class Shape:
    def area(self) -> float:
        raise NotImplementedError


def main() -> None:
    print(Shape().area())


if __name__ == "__main__":
    main()
