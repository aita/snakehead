"""Classes defined in the functions of typed code."""

from dataclasses import dataclass
from functools import cache


def total(xs: list[int]) -> int:
    @dataclass
    class Sum:
        n: int = 0

        def add(self, other: "Sum") -> "Sum":
            return Sum(self.n + other.n)

    out: Sum = Sum()
    for x in xs:
        out = out.add(Sum(x))
    return out.n


class Shelf:
    def sizes(self, names: list[str]) -> list[str]:
        class Book:
            def __init__(self, name: str) -> None:
                self.name = name

            def __repr__(self) -> str:
                return f"<{self.name}>"

        books: list[Book] = [Book(n) for n in names]
        return [repr(b) for b in books] + [type(books[0]).__name__]


def squares(n: int) -> int:
    class Square:
        @cache
        def of(self, x: int) -> int:
            print("of", x)
            return x * x

    s = Square()
    return s.of(n) + s.of(n)


print(total([1, 2, 3]), squares(3))
print(Shelf().sizes(["a", "bc"]))
