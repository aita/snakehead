# Classes the slice translates: a dataclass's methods, and a class with its own __init__, whose
# C(...) the slice makes with the values the __init__ first stores, then runs the rest of it.
# Methods are functions taking the object first. tests/formal_test.py also runs it under the
# verified interpreter and CPython.
from dataclasses import dataclass


class Counter:
    def __init__(self, start: int, name: str) -> None:
        self.n = start
        self.name = name
        if start < 0:
            self.n = 0
            return
        self.n += 1

    def bump(self, k: int) -> int:
        if k == 0:
            raise ValueError("no step")
        self.n += k
        return self.n

    def label(self) -> str:
        return f"{self.name}={self.n}"


@dataclass
class P:
    x: int
    y: int

    def norm1(self) -> int:
        return self.x + self.y

    def scaled(self, k: int) -> "P":
        return P(self.x * k, self.y * k)


def main() -> None:
    c = Counter(-5, "c")
    c.bump(3)
    d = Counter(2, "d")
    print(c.bump(4), c.label(), d.label(), P(2, 3).scaled(2).norm1())
    try:
        d.bump(0)
    except ValueError:
        print("caught", d.label())


main()
