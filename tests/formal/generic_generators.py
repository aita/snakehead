# Generators' bodies: a yield gives a value out and takes the one sent, and anything may happen
# in between; a call of a generator only makes it. Bounded type parameters: a value read as its
# bound is an opaque part, and in an instance a value of the instance's class.
from collections.abc import Generator, Iterator


class Shape:
    def __init__(self, n: int) -> None:
        self.n = n

    def area(self) -> int:
        return self.n


class Sq(Shape):
    def area(self) -> int:
        return self.n * self.n


def largest[S: Shape](xs: list[S]) -> S:
    best = xs[0]
    for x in xs:
        if x.area() > best.area():
            best = x
    return best


def bump[S: Shape](x: S) -> S:
    x.n += 1
    x.n = x.n + 1
    return x


def add[N: int](a: N, b: N) -> int:
    return a + b


class Pen[S: Shape]:
    def __init__(self, s: S) -> None:
        self.s = s

    def get(self) -> S:
        return bump(self.s)


def each[T](xs: list[T]) -> Generator[T, int, int]:
    n = 0
    for x in xs:
        k = yield x
        n += k
    return n


def twice[T](xs: list[T]) -> Generator[T, int, int]:
    a = yield from each(xs)
    b = yield from each(xs)
    return a + b


def evens(n: int) -> Iterator[int]:
    try:
        for i in range(n):
            if i % 2 == 0:
                yield i
    finally:
        print("done")


def stops(n: int) -> Iterator[int]:
    yield n
    if n > 1:
        raise StopIteration


def main() -> None:
    print(largest([Sq(1), Sq(3)]).n, bump(Shape(1)).n, bump(Sq(1)).n, add(1, 2), Pen(Sq(2)).get().n)
    t = twice([1, 2])
    print(next(t), t.send(2), t.send(3), t.send(4))
    print(list(evens(5)), list(stops(1)))
    try:
        print(list(stops(2)))
    except RuntimeError as e:
        print("RuntimeError", e)


main()
