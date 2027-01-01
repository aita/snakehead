"""Constrained generic generators and generator methods: a generator whose body uses
per-type operations is checked once per combination of its constraints, each combination an
explicit specialisation of the generator's class template; `yield from` a constrained
generator, a Generator[Y, S, R] return, two constrained parameters, a method's own constrained
type parameter, and the header form (`cxx-modules = false`) all work."""

from collections.abc import Generator, Iterator


def doubles[T: (int, float)](x: T) -> Iterator[T]:
    yield x * 2
    yield x + 1


def labelled[T: (int, float)](xs: list[T]) -> Generator[T, None, T]:
    for x in xs:
        yield x * 2
    return xs[0]


def chained[T: (int, float)](x: T) -> Iterator[T]:
    yield from doubles(x)
    yield x - 1


def sums[T: (int, float), U: (int, float)](a: T, b: U) -> Iterator[tuple[T, U]]:
    yield (a * 2, b + 1)
    yield (a - 1, b * 3)


class Seq:
    def items[T: (int, float)](self, x: T) -> Iterator[T]:
        yield x * 2
        yield x * 3


def main() -> None:
    for a in doubles(2):
        print(a)
    for b in doubles(1.5):
        print(b)
    for c in labelled([1, 2]):
        print(c)
    for d in labelled([0.5, 1.5]):
        print(d)
    for e in chained(5):
        print(e)
    for f in chained(2.5):
        print(f)
    s = Seq()
    for g in s.items(3):
        print(g)
    for h in s.items(1.5):
        print(h)
    for i in sums(1, 2):
        print(i)
    for j in sums(1.5, 0.5):
        print(j)


if __name__ == "__main__":
    main()
