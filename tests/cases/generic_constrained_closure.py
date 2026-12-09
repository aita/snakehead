"""Closures inside constrained generic functions and methods: a nested def, a lambda
whose type the hint writes, and one whose type a call settles; each combination is checked on
its own, and each instance's closure struct has its own C++ name, so the int and float
instances do not share one. In a method of a constrained generic class each combination's
closures belong to the class, which writes them (a lambda, one reading self, a nested def)."""

from collections.abc import Callable


def doubled[T: (int, float)](xs: list[T]) -> list[T]:
    f: Callable[[T], T] = lambda v: v * 2
    return [f(x) for x in xs]


def scaled[T: (int, float)](x: T) -> T:
    def by(k: int) -> int:
        return k * 2
    return x * by(1)


class Calc:
    def scaled[T: (int, float)](self, x: T) -> T:
        # the lambda's type is settled by f(1), the same for both combinations (the hint is
        # the one `snakehead annotate` writes; tests/infer/generic_constrained.py leaves it out)
        f: Callable[[int], int] = lambda v: v * 2
        return x * 2 + f(1)

    def tripled[T: (int, float)](self, xs: list[T]) -> list[T]:
        g: Callable[[T], T] = lambda v: v * 3
        return [g(x) for x in xs]


class Box[T: (int, float)]:
    def __init__(self, x: T) -> None:
        self.x: T = x

    def scaled(self) -> T:
        f: Callable[[T], T] = lambda v: v * 3
        return f(self.x)

    def nested(self) -> T:
        def g(v: T) -> T:
            return v * 2
        return g(self.x)

    def from_self(self) -> T:
        h: Callable[[], T] = lambda: self.x + 1
        return h()


def main() -> None:
    print(doubled([1, 2, 3]))
    print(doubled([0.5, 1.5]))
    print(scaled(2), scaled(1.5))
    c = Calc()
    print(c.scaled(2), c.scaled(1.5))
    print(c.tripled([1, 2]))
    print(c.tripled([0.5, 1.0]))
    b = Box(2)
    print(b.scaled(), b.nested(), b.from_self())
    d: Box[float] = Box(1.5)
    print(d.scaled(), d.nested(), d.from_self())


if __name__ == "__main__":
    main()
