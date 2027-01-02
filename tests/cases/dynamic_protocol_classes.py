# snakehead: mode=python
"""A Protocol and a TypedDict in code without hints: neither makes an object of its own."""
from typing import Protocol, TypedDict


class HasArea(Protocol):
    def area(self): ...


class Square:
    def __init__(self, n):
        self.n = n

    def area(self):
        return self.n * self.n


class Movie(TypedDict):
    title: str
    year: int


def total(shapes):
    return sum([s.area() for s in shapes])


def either(x):
    return x is None, x is not None


print(total([Square(2), Square(3)]), either(1), either("a"), either(None))
m = Movie(title="Alien", year=1979)
print(m["year"], m["title"])
