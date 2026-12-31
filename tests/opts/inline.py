"""inline: what goes in the place of its call, and each precondition that fails (with SNAKEHEAD_INLINE=1)."""

from dataclasses import dataclass


@dataclass(frozen=True)
class Point:
    x: int

    def right(self, k: int) -> int:
        return self.x + k


class Box:
    def __init__(self) -> None:
        self.n = 0
        self.set(1)

    def get(self) -> int:
        return self.n

    def set(self, v: int) -> None:
        self.n = v

    def maybe(self, a: int, b: int) -> int:
        if a > 0:
            if b > 0:
                return 1
            a = b
        return a

    def shown(self) -> int:
        return 1


class Sub(Box):
    def shown(self) -> int:
        return 2


def twice(n: int) -> int:
    return n * 2


def quad(n: int) -> int:
    return twice(twice(n))


def total(xs: list[int]) -> int:
    t = 0
    for x in xs:
        t += twice(x)
    return t


def large(a: int, b: int) -> int:
    return a * b + a * b - a * b + a * b - a * b + a * b - a * b + a * b - a * b + a * b - a * b + a * b - a * b + a * b - a * b


def main(b: Box, p: Point) -> None:
    b.set(b.get() + 1)
    print(quad(b.get()), b.maybe(1, 2), b.shown(), p.right(3))
    print(total([1, 2]), large(3, 4), Sub().get())


main(Box(), Point(1))


def down(n: int) -> int:
    if n <= 0:
        return 0
    return down(n - 1) + 1


def both(n: int) -> int:
    if n > 3:
        return both(n - 1)
    return both(n - 2) if n > 0 else 0


print(down(5), both(5))
