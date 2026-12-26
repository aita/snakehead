# Int parameters and results that are machine integers in the C++, each call of the function being known
# (Semantic.Field_ranges; docs/design/program-ranges.md), beside those that stay ints of any size.
from __future__ import annotations

from collections.abc import Callable, Iterator


# -- the edges of the small ints --


def most(n: int) -> int:
    return n


def past(n: int) -> int:             # (one past them: an int)
    return n


def least(n: int) -> int:
    return n - 0


def twice(n: int) -> int:            # (the parameter fits, the result does not)
    return n * 2


def far(n: int) -> int:              # (nor does either)
    return n**3 % 2**70


# -- recursion --


def count(n: int) -> int:            # n != 1 ends it
    return 1 if n == 1 else (count(n - 1) + 1) % 1000


def down(n: int, step: int = 1) -> int:
    if n != 0:
        return down(n - step, step=step) & 255
    return 77


def up(c: int) -> int:
    if c == 7:
        return 0
    return up(c + 1) + 1


def fact(n: int) -> int:             # (the result has no bound)
    return 1 if n < 2 else n * fact(n - 1)


def even(n: int) -> bool:
    return True if n == 0 else odd(n - 1)


def odd(n: int) -> bool:
    return False if n == 0 else even(n - 1)


# -- defaults, keywords, an assigned parameter, a parameter a closure takes --


def box(x: int, lo: int = -10, hi: int = 10, *, by: int = 1) -> int:
    return min(max(x * by, lo), hi)


def halves(n: int) -> int:
    steps = 0
    while n > 1:
        n //= 2
        steps += 1
    return steps


def adder(k: int) -> Callable[[int], int]:
    def add(x: int) -> int:
        return x + k

    return add


def nested(k: int) -> int:
    def inner(x: int) -> int:
        return x * k

    return inner(3) + inner(4)


# -- functions that are values too --


def value(n: int) -> int:
    return n + 1


def both(n: int) -> int:
    return n - 1


def apply(f: Callable[[int], int], n: int) -> int:
    return f(n)


def numbers(n: int, k: int = 3) -> Iterator[int]:
    for i in range(n):
        yield i * k


# -- methods --


class Shape:
    def __init__(self, w: int, h: int = 2) -> None:
        self.w = w
        self.h = h

    def area(self, k: int) -> int:
        return (self.w * self.h * k) % 1000

    def grow(self, by: int) -> None:
        self.w += by
        if self.w > 500:
            self.w = 0

    def name(self, n: int) -> str:
        return f"shape {n}"

    @staticmethod
    def fixed(n: int) -> int:
        return n * 5

    @property
    def size(self) -> int:
        return self.w + 1

    def __len__(self) -> int:
        return 5

    def __getitem__(self, i: int) -> int:
        return i * 10

    def __add__(self, n: int) -> int:
        return self.w + n


class Square(Shape):
    def __init__(self, w: int) -> None:
        super().__init__(w + 1, w)

    def area(self, k: int) -> int:
        return super().area(k + 1) + 1

    def name(self, n: int) -> str:
        return f"square {n}" + super().name(n * 2)


class Cube(Square):
    def area(self, k: int) -> int:
        return self.w * k


class Other:
    """A method of the same name, of no class above or below: a function of its own."""

    def __init__(self, n: int = 4) -> None:   # (the class is a value too, in a class method's call: an int)
        self.n = n

    @classmethod
    def made(cls, n: int) -> Other:
        return Other(n)

    def area(self, k: int) -> int:
        return k + 2**70


# -- try, with, and an exception in between --


class Guard:
    def __enter__(self) -> Guard:
        return self

    def __exit__(self, *a: object) -> None:
        print("left")


def tried(a: int, b: int) -> int:
    try:
        return a // b
    except ZeroDivisionError:
        return -1
    finally:
        print("finally", a, b)


def inside(a: int) -> int:
    with Guard():
        if a > 2:
            return a % 7
    return 9


def raises(n: int) -> int:
    if n > 3:
        raise ValueError(n)
    return n


def flag(b: bool, n: int) -> int:
    return n + b


def main() -> None:
    print(most(2**62 - 1), most(-(2**62)), past(2**62), past(2**62 - 1), least(-(2**62)), most(2**62 - 1) + 1)
    print(twice(2**62 - 1), twice(-(2**62)), twice(3), far(2**62), far(-5))
    print(count(1), count(300), down(0), down(9), down(8, step=2), up(3), up(0), fact(25), even(10), odd(7))
    print(box(5), box(50), box(-50), box(3, by=4), box(1, hi=0), box(9, -1, 3), box(hi=2, x=7))
    print(halves(100), halves(1), adder(3)(4), adder(10)(2**70), nested(5))
    print(value(1), apply(value, 2**80), both(2), apply(both, 3), list(numbers(4)), sum(numbers(3, k=2**60)))
    for s in [Shape(3), Square(4), Cube(5), Shape(6, h=6)]:
        s.grow(3)
        print(s.w, s.h, s.area(2), s.area(k=3), s.name(1), s.fixed(2), s.size, len(s), s[2**65], s + 1)
        s.grow(499)
        print(s.w)
    print(Other().area(1), Other.made(2**65).n, Other().n, Square(1).area(1) * 2**62, [Shape.fixed(i) for i in range(3)])
    print(tried(7, 2), tried(1, 0), inside(1), inside(40))
    try:
        print(raises(2) + raises(4))
    except ValueError as e:
        print("ValueError", e)
    print(flag(True, 3), flag(n=4, b=False), max(count(5), count(6)), str(count(3)), f"{down(3):05d}", {count(2): up(6)}, (up(5), [up(4)]))
    n = count(9)
    n *= 2**62
    print(n, count(4) ** 100 % 1000007, -count(2), ~down(1), count(3) / 2, count(3) == 3.0, hash(count(8)), bool(up(7)))
    x = most(5) if n else past(6)
    print(x, x + n, count(2) + count(3) << 61, count(2) << 70)


main()
