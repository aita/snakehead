# expect: AttributeError: 'Maybe' object has no attribute 'x'
# expect-line: 33
# expect-cpython: AttributeError
""", decision 3: a dataclass above a class whose __init__ may skip the dataclass's:
repr() of a dataclass whose field is such an object: Box's generated
__repr__ calls Pair's, whose read of x raises AttributeError, reported at the line of the repr()."""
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
    print(repr(Box(c, 2)))


if __name__ == "__main__":
    main()
