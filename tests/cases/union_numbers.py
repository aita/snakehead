# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Arithmetic on an int | float that a hint writes in dynamic code: an int stays an int, as in CPython (SPEC.md 8.1, item 23).
from dataclasses import dataclass


@dataclass
class Vec:
    x: int | float
    y: int | float

    def __add__(self, o: "Vec") -> "Vec":
        return Vec(self.x + o.x, self.y + o.y)

    def scale(self, k: int | float) -> "Vec":
        return Vec(self.x * k, k * self.y)

    def grow(self) -> None:
        self.x += 1
        self.y *= 0.5


def ops(a: int | float, b: int | float) -> list[int | float]:
    return [a + b, a - b, a * b, a / b, a // b, a % b, -a, +a, a**2, abs(a), 1 - a, a * 2.0]


def tests(a: int | float, b: int | float) -> list[bool]:
    return [a < b, a <= b, a == b, a != b, a > b, a >= b, a < 1, 0 < a < 10, bool(a), not a]


def total(xs: list[int | float]) -> int | float:
    t: int | float = 0
    for x in xs:
        t += x
    while t > 100:
        t = t / 2
    return t


def main() -> None:
    v = Vec(1, 2.5) + Vec(2, 1)
    v.grow()
    print(v, v.scale(2), v.scale(0.5))
    pairs: list[tuple[int | float, int | float]] = [(7, 2), (7, 2.0), (-7.5, 2), (2**80, 3), (2**80, 0.5), (0.5, 0.25)]
    for a, b in pairs:
        print(ops(a, b), tests(a, b))
    print([a ** b for a, b in pairs[:3]])
    print([(int(a), float(b)) for a, b in pairs])
    print(total([1, 2, 3]), total([1, 2.5]), total([500, 1]), total([]))
    try:
        print(ops(1, 0))
    except ZeroDivisionError as e:
        print(e)
    try:
        print(ops(2**2000, 0.5))
    except OverflowError as e:
        print(e)

    print([round(a) for a, b in pairs], max(1, 2.5), [max(a, b) for a, b in pairs], [min(a, 1) for a, b in pairs])
    print([divmod(a, b) for a, b in pairs[:3]], sum([a for a, b in pairs]), [half(a) for a, b in pairs])


def half(x: float) -> float:
    return x / 2


main()
