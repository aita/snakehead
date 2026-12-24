# SPDX-License-Identifier: MIT
# snakehead.types.Numeric: a body checked for each number type, which the calls choose; a fixed width given for a T is one
from snakehead.types import Numeric, Ordered, i8, i32, u8, u64


def poly[T: Numeric](x: T) -> T:
    return x * x + 2 * x + 1


def total[T: Numeric](xs: list[T], start: T) -> T:
    n = start
    for x in xs:
        n += x
    return n


def dot[T: Numeric](a: list[T], b: list[T], zero: T) -> T:
    return total([x * y for x, y in zip(a, b)], zero)


def clamp[T: Numeric](x: T, lo: T, hi: T) -> T:
    return lo if x < lo else hi if x > hi else x


def sign[T: Numeric](x: T) -> int:
    return -1 if x < 0 else 1 if x > 0 else 0


def flip[T: Numeric](x: T) -> T:
    y: T = -x
    return 10 - y


def scaled[S: Numeric, T: Numeric](x: S, y: T) -> tuple[S, T]:
    return 2 * x, y * 3


def largest[T: Ordered](a: T, b: T) -> T:
    return a if a > b else b


class Sums:
    def __init__(self) -> None:
        self.calls = 0

    def add[T: Numeric](self, a: T, b: T) -> T:
        self.calls += 1
        return a + b


print(poly(3), poly(2.5), poly(i32(70000)), poly(u8(20)), poly(10**20))
print(
    total([1, 2], 0),
    total([1.5, 2.5], 0.0),
    total([u8(200), u8(100)], u8(0)),
    dot([1, 2], [3, 4], 0),
    dot([i8(100)], [i8(2)], i8(0)),
)
print(
    clamp(5, 1, 3),
    clamp(0.5, 1.0, 3.0),
    sign(-3),
    sign(2.5),
    sign(u64(0)),
    flip(3),
    flip(1.5),
    flip(i8(-120)),
)
print(scaled(i8(100), 1.5), scaled(2, u8(100)))
s = Sums()
print(
    s.add(1, 2),
    s.add(1.5, 2.5),
    s.add(i32(2**31 - 1), i32(1)),
    s.calls,
    largest(i32(4), i32(7)),
)
