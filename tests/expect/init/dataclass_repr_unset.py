# expect: AttributeError: 'Maybe' object has no attribute 'x'
# expect-line: 30
# expect-cpython: AttributeError
""", decision 3: a dataclass above a class whose __init__ may skip the dataclass's.
Its generated __repr__ reads the fields in order through their bits: here y is set and x is
not, so the AttributeError names x, as CPython's, at the line that called repr() (CPython's
generated method has no line of the program)."""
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


def main() -> None:
    a: Pair = Maybe(True)
    print(repr(a))
    b: Pair = Maybe(False)
    b.y = "z"
    print(b.y)
    print(repr(b))


if __name__ == "__main__":
    main()
