"""cls(...) and type(self)(...) of a base class's methods for its subclasses' objects, @final ones
too, and class methods called before a subclass's class statement."""
from abc import ABC, abstractmethod
from typing import Self, final


class A:
    names = ["a"]

    def __init__(self, x: int) -> None:
        self.x = x

    @classmethod
    def make(cls, x: int) -> "A":
        return cls(x)

    @classmethod
    def own(cls, x: int) -> Self:
        return cls(x)

    @classmethod
    def count(cls) -> int:
        return len(cls.names)

    def copy(self) -> Self:
        return type(self)(self.x)


print(type(A.make(1)).__name__, A.count())


@final
class Last(A):
    names = ["l", "m"]


class Mid(A):
    def twice(self) -> int:
        return self.x * 2


@final
class Low(Mid):
    def copy(self) -> Self:
        return type(self)(self.x + 1)

    @classmethod
    def low(cls) -> Self:
        return cls(9)


class Shape(ABC):
    @classmethod
    def unit(cls) -> Self:
        return cls()

    def another(self) -> Self:
        return type(self)()

    @abstractmethod
    def sides(self) -> int: ...


@final
class Square(Shape):
    def sides(self) -> int:
        return 4


print(type(Last.make(2)).__name__, type(Last.own(3)).__name__, Last.count())
print(type(Low.make(2)).__name__, Low.own(3).twice(), Low.low().x)
print(Square.unit().sides())
shape: Shape = Square()
print(shape.another().sides())
kept: list[A] = [A(1), Mid(3), Low(5), Last(7)]
for a in kept:
    c = a.copy()
    print(type(c).__name__, c.x)
print(Mid(4).copy().twice(), Low(1).copy().twice())
