"""Function values that a function only calls, given by their C++ type in an optimised build (docs/design/hir-opt.md)."""
from typing import Callable


class Items[T]:
    def __init__(self) -> None:
        self.xs: list[T] = []

    def each(self, f: Callable[[T], None]) -> None:
        for x in self.xs:
            f(x)

    def some(self, f: Callable[[T], bool]) -> bool:
        for x in self.xs:
            if f(x):
                return True
        return False

    def add(self, x: T) -> None:
        self.xs.append(x)


class Holder:
    def __init__(self) -> None:
        self.items: Items[int] = Items()
        self.kept: Callable[[int], None] | None = None
        self.last: Callable[[int], int] = double

    def each(self, f: Callable[[int], None]) -> None:
        self.items.each(f)

    def has(self, n: int) -> bool:
        return self.items.some(lambda x: x == n)

    def keep(self, f: Callable[[int], None]) -> None:
        self.kept = f

    def total(self) -> int:
        n = 0

        def add(x: int) -> None:
            nonlocal n
            n += x

        self.each(add)
        self.each(add)
        return n


class Louder(Holder):
    def each(self, f: Callable[[int], None]) -> None:
        print("louder")
        super().each(f)


def double(x: int) -> int:
    return x * 2


def away(x: int) -> int:
    return x if x > 0 else -x


def twice(f: Callable[[int], int], x: int) -> int:
    return f(f(x))


def pick(first: bool, f: Callable[[int], int], g: Callable[[int], int]) -> int:
    return twice(f if first else g, 3)


def changed(f: Callable[[int], int], x: int) -> int:
    if x > 3:
        f = double
    return f(x)


def defaulted(x: int, f: Callable[[int], int] = double) -> int:
    return f(x)


def inside(f: Callable[[int], int]) -> Callable[[int], int]:
    return lambda x: f(x) + 1


def down(f: Callable[[int], None], n: int) -> None:
    if n > 0:
        f(n)
        down(f, n - 1)


def texts(f: Callable[[str, list[int]], str], n: int) -> list[str]:
    out: list[str] = []
    for i in range(n):
        out.append(f(str(i), [i] * 20))
    return out


def fails(f: Callable[[int], int]) -> int:
    return f(0)


def reciprocal(x: int) -> int:
    return 100 // x


def make(f: Callable[[], int]) -> int:
    return f() + 1


def main() -> None:
    h = Holder()
    for i in range(5):
        h.items.add(i)
    print(h.has(3), h.has(9), h.total(), Louder().total())
    seen: list[int] = []
    h.each(seen.append)
    other = Holder()
    h.each(other.items.add)
    print(seen, other.items.xs)
    h.keep(lambda x: print("kept", x))
    if h.kept is not None:
        h.kept(1)
    big = 10**30
    print(twice(double, big), twice(lambda x: x + big, 1), twice(h.last, 5), twice(inside(double), 4))
    print(pick(True, double, away), pick(False, double, lambda x: -x))
    print(changed(away, -5), changed(away, 7), defaulted(4), defaulted(4, away))
    down(lambda n: print("at", n), 3)
    names = Items[str]()
    names.add("a")
    names.add("b")
    joined: list[str] = []
    names.each(lambda s: joined.append(s + "!" * len(joined)))
    print(joined, names.some(lambda s: s > "a"))
    prefix = "p" * 3
    print(texts(lambda s, xs: prefix + s + str(sum(xs)), 4))
    fs: list[Callable[[int], int]] = [double, away, lambda x: x - 1]
    print([twice(f, -3) for f in fs], make(lambda: big))
    try:
        print(fails(reciprocal))
    except ZeroDivisionError as e:
        print(e)
    try:
        print(fails(lambda x: [1][x + 5]))
    except IndexError as e:
        print(e)


main()
