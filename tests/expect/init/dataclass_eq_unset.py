# expect: AttributeError: 'Maybe' object has no attribute 'x'
# expect-line: 31
# expect-cpython: AttributeError
""", decision 3: a dataclass above a class whose __init__ may skip the dataclass's.
Its generated __eq__ compares objects of one class field by field, each read through its bit:
here the left object has every field and the right one lacks x, so the AttributeError names x,
as CPython's (3.12 builds the tuples of both first, 3.13 on compares field by field: both read
x of the right object before anything else is missing), at the line of the ==."""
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
    b: Pair = Maybe(False)
    print(a == Maybe(True))
    b.y = "a"
    print(b.y)
    print(a == b)


if __name__ == "__main__":
    main()
