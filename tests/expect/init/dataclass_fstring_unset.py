# expect: AttributeError: 'Maybe' object has no attribute 'x'
# expect-line: 33
# expect-cpython: AttributeError
""", decision 3: a dataclass above a class whose __init__ may skip the dataclass's:
an f-string of an object whose x is not set: object.__format__, then
__str__, then the generated __repr__ raise AttributeError, reported at the f-string's line."""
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
    print(f"{c}")


if __name__ == "__main__":
    main()
