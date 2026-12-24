# SPDX-License-Identifier: MIT
# A T: Numeric, of a function and of a class, given a type parameter with a list of types
from snakehead.types import Numeric, i32


def poly[T: Numeric](x: T) -> T:
    return x * x + 1


class Vec[T: Numeric]:
    def __init__(self, x: T) -> None:
        self.x = x

    def twice(self) -> T:
        return self.x * 2


def both[T: (int, float)](x: T) -> T:
    return poly(x)


def made[T: (int, float)](x: T) -> T:
    return Vec(x).twice()


print(both(3), both(1.5), poly(i32(4)), made(4), made(2.5))
