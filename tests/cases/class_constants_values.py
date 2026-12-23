"""Class constants C++ has no constant expression for (true division, a float's // and %,
arithmetic on bools), ones of names and attributes, and ones holding a function or a class."""
from collections.abc import Callable
from typing import ClassVar, Final

SCALE: Final = 7.5
ON: Final = True


def twice(x: int) -> int:
    return x * 2


class Dog:
    legs = 4

    def __init__(self, n: int) -> None:
        self.n = n


class Values:
    RATIO = 1 / 3
    half = 7.5 // 2
    rem: Final = 7.5 % 2
    n = True + 1
    neg = -True
    shifted = True << 2
    both = True | False
    whole = 7 // 2
    mod = -7 % 3
    inv = ~5
    mix = 1 + 2.5
    double = RATIO * 2
    legs = Dog.legs
    size = whole
    data = b"x"
    a: ClassVar[float] = 1 / 4
    b: ClassVar[float] = SCALE // 2
    c: ClassVar[int] = ON + 1
    d: ClassVar[float] = 7.5 % 2


class Other(Values):
    n = 5
    RATIO = 0.5


for v in [Values(), Other()]:
    print(v.RATIO, v.half, v.rem, v.n, v.neg, v.shifted, v.both, v.whole, v.mod, v.inv, v.mix)
    print(v.double, v.legs, v.size, v.data, v.a, v.b, v.c, v.d)


class Calls:
    key: Callable[[int], int] = lambda x: x + 1
    other: ClassVar[Callable[[int], int]] = twice
    named = twice
    kind: type[Dog] = Dog

    @classmethod
    def through(cls) -> int:
        k = cls.key
        return k(2) + cls.other(3)

    def make(self) -> int:
        return self.kind(3).n


key = Calls.key
print(key(3), Calls.key(3), Calls.other(5), Calls.named(6), Calls.through())
print(Calls().make(), Calls.kind(5).n)
