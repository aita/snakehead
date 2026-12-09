"""A user __eq__ or __ne__ that raises, called by == or !=: the exception is tested right
after the comparison, caught by the try around it or passed on from a function, as in CPython;
the last one is uncaught."""
from typing import Any


class Strict:
    def __init__(self, v: int) -> None:
        self.v = v

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, Strict):
            return False
        if other.v < 0:
            raise ValueError("negative")
        return self.v == other.v

    def __ne__(self, other: Any) -> bool:
        if isinstance(other, Strict) and other.v == 0:
            raise KeyError("zero")
        return not isinstance(other, Strict) or self.v != other.v


def check(a: Strict, b: Strict) -> bool:
    return a == b


def main() -> None:
    a = Strict(1)
    try:
        print(a == Strict(-1))
    except ValueError as e:
        print("caught", e)
    try:
        r = a != Strict(0)
        print("no", r)
    except KeyError as e:
        print("caught", e)
    print(a == Strict(1), a != Strict(2))
    try:
        print(check(a, Strict(1)), check(a, Strict(-5)))
    except ValueError as e:
        print("caught in call", e)
    print(a == Strict(-2) or True)


main()
