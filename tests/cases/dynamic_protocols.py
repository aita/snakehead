# snakehead: mode=python
# A Protocol in dynamic code is an ordinary class: it says nothing as a hint, and isinstance() asks for its members.
import typing
from typing import Protocol, runtime_checkable


@runtime_checkable
class HasArea(Protocol):
    sides: int

    def area(self): ...


@runtime_checkable
class Named(HasArea, Protocol):
    """An area with a name"""

    def name(self, n: int = ...) -> str: ...


class Sized(typing.Protocol):
    @property
    def size(self) -> int: ...

    def __len__(self) -> int: ...


class Sq:
    sides = 4

    def __init__(self, a):
        self.a = a

    def area(self):
        return self.a**2


class Ex(Named):
    def __init__(self):
        self.sides = 1

    def area(self):
        return 0

    def name(self):
        return "ex"


class Lazy(HasArea):
    pass


class Bag(Sized):
    size = 7

    def __len__(self):
        return 3


def f(x: HasArea, ys: list[HasArea] = []):
    return [y.area() for y in [x, *ys]]


def g(x: Sized) -> int:
    return x.size + len(x)


for x in (Sq(2), Ex(), 3, None, "a", Lazy()):
    print(isinstance(x, HasArea), isinstance(x, Named), isinstance(x, (int, Sq)))
print(f(Sq(3), [Ex()]), Lazy().area(), HasArea.__name__, g(Bag()), typing.cast(HasArea, Sq(1)).area())
