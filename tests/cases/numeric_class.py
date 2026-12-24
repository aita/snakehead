# SPDX-License-Identifier: MIT
# A class's type parameter bound by snakehead.types.Numeric: a vector, a dataclass over it, and a function over both
from dataclasses import dataclass

from snakehead.types import Numeric, i8, i32, u8


class Vec[T: Numeric]:
    def __init__(self, x: T, y: T) -> None:
        self.x = x
        self.y = y

    def __add__(self, other: "Vec[T]") -> "Vec[T]":
        return Vec(self.x + other.x, self.y + other.y)

    def __sub__(self, other: "Vec[T]") -> "Vec[T]":
        return Vec(self.x - other.x, self.y - other.y)

    def __neg__(self) -> "Vec[T]":
        return Vec(-self.x, -self.y)

    def scale(self, k: T) -> "Vec[T]":
        return Vec(self.x * k, self.y * k)

    def dot(self, other: "Vec[T]") -> T:
        return self.x * other.x + self.y * other.y

    def twice(self) -> "Vec[T]":
        return Vec(2 * self.x, 2 * self.y)

    def move(self, by: "Vec[T]") -> None:
        self.x += by.x
        self.y += by.y

    def longer(self, other: "Vec[T]") -> bool:
        return self.dot(self) > other.dot(other)

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Vec) and self.x == other.x and self.y == other.y

    def __repr__(self) -> str:
        return f"Vec({self.x}, {self.y})"


@dataclass
class Body[T: Numeric]:
    at: Vec[T]
    speed: Vec[T]
    mass: T

    def step(self) -> None:
        self.at.move(self.speed)

    def push(self) -> Vec[T]:
        return self.speed.scale(self.mass)


class Grid:
    def __init__(self) -> None:
        self.cells: list[Vec[u8]] = [Vec(u8(1), u8(2))]


def total[T: Numeric](vs: list[Vec[T]], zero: Vec[T]) -> Vec[T]:
    out = zero
    for v in vs:
        out = out + v
    return out


a, b = Vec(1, 2), Vec(1.5, 2.5)
c = Vec(i8(100), i8(-100))
print(
    a + a,
    b - b,
    -a,
    a.scale(3),
    b.dot(b),
    a.twice(),
    a == a,
    a == Vec(1, 3),
    a.x,
    b.longer(b.twice()),
)
print(c + c, c.twice(), c.dot(c), -c)
p = Body(Vec(0.0, 0.0), Vec(1.0, 0.5), 2.0)
p.step()
p.step()
print(p.at, p.push(), p)
q = Body(Vec(i32(2**31 - 1), i32(0)), Vec(i32(1), i32(1)), i32(3))
q.step()
print(q.at, q.push().dot(q.at), Grid().cells[0].twice())
print(total([a, a.twice()], Vec(0, 0)), total([b], b), Vec(10**20, 1).twice())
