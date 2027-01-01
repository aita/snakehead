# snakehead: mode=python
"""Protocols that are values: isinstance() with one that only the run knows."""
from typing import Protocol, runtime_checkable


@runtime_checkable
class HasX(Protocol):
    x: int


@runtime_checkable
class Goes(Protocol):
    def go(self) -> int: ...
    def stop(self) -> int: ...


@runtime_checkable
class Both(Goes, Protocol):
    y: int


class Unmarked(Protocol):
    def go(self) -> int: ...


class Empty:
    pass


class WithX:
    def __init__(self):
        self.x = 1


class ClassX:
    x = 2


class PropX:
    @property
    def x(self):
        return 3


class Late:
    def __init__(self):
        for name in "xy":
            setattr(self, name, 0)


class Runner:
    def go(self):
        return 1

    def stop(self):
        return 0


class RunnerY(Runner):
    y = 5


class NoStop:
    stop = None

    def go(self):
        return 1


class Nominal(Goes):
    pass


class NominalX(HasX):
    def __init__(self, x):
        self.x = x


protocols = [HasX, Goes, Both]
values = [cls() for cls in (Empty, WithX, ClassX, PropX, Late, Runner, RunnerY, NoStop, Nominal)] + [NominalX(1), 5, "x", None, [1]]
for p in protocols:
    print(p.__name__, [isinstance(v, p) for v in values])
print([isinstance(v, (p, int)) for v in values for p in protocols].count(True))
print([isinstance(Nominal(), c) for c in (Nominal, NominalX, Goes)], NominalX(4).x)


def attempt(f, *a):
    try:
        return f(*a)
    except TypeError as e:
        return str(e)


print(attempt(lambda: 1 + "a"))
for p in [Unmarked, HasX]:
    try:
        print(isinstance(Empty(), p))
    except TypeError as e:
        print(e)
    try:
        print(p())
    except TypeError as e:
        print(e)
print(issubclass(Nominal, protocols[1]), isinstance(WithX(), HasX), isinstance(Empty(), HasX))
