# expect: AttributeError: 'Maybe' object has no attribute 'x'
# expect-line: 34
# expect-cpython: AttributeError
""", decision 3: a dataclass above a class whose __init__ may skip the dataclass's:
print(x) of an object whose x is not set: CPython's __repr__, reached
through object.__str__, raises AttributeError, reported at the print's line (CPython's generated
methods have no line of the program; the compiled report passes their frames, review)."""
from dataclasses import dataclass


@dataclass
class Pair:
    x: int
    y: str


class Maybe(Pair):
    def __init__(self, ready: bool) -> None:
        self.ready = ready
        if ready:
            super().__init__(1, "a")


@dataclass
class Box:
    p: Pair
    n: int


def main() -> None:
    c: Pair = Maybe(False)
    c.y = "b"
    print(c.y)
    print(c)


if __name__ == "__main__":
    main()
