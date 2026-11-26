"""Generic generators: a generator of a type parameter (a class template), used with ints,
strs and objects; one returning a value of its type parameter, delegated to with yield from;
a generic generator with a finally, closed by a loop's break; a pair
generator with two type parameters; generator methods of a generic class (as a loop's
iterable, delegated to, held in a variable)."""
from collections.abc import Generator, Iterator


class Point:
    def __init__(self, x: int) -> None:
        self.x = x

    def __repr__(self) -> str:
        return f"Point({self.x})"


def each[T](xs: list[T]) -> Iterator[T]:
    for x in xs:
        yield x


def last_of[T](xs: list[T]) -> Generator[T, None, T]:
    for x in xs:
        yield x
    return xs[-1]


def tagged[T](xs: list[T]) -> Iterator[T]:
    try:
        for x in xs:
            yield x
    finally:
        print("tagged closed")


def pairs[K, V](ks: list[K], vs: list[V]) -> Iterator[tuple[K, V]]:
    for i in range(min(len(ks), len(vs))):
        yield (ks[i], vs[i])


class Bag[T]:
    def __init__(self, items: list[T]) -> None:
        self.items = items

    def each(self) -> Iterator[T]:
        for x in self.items:
            yield x

    def twice(self, n: int) -> Iterator[T]:
        for _ in range(n):
            yield from self.each()


def again(xs: list[int]) -> Iterator[int]:
    r = yield from last_of(xs)
    print("last", r)
    yield r * 10


def main() -> None:
    for n in each([1, 2, 3]):
        print(n)
    for s in each(["a", "b"]):
        print(s)
    for p in each([Point(1), Point(2)]):
        print(p, p.x)
    for v in again([4, 5]):
        print("again", v)
    for t in tagged([7, 8, 9]):
        print(t)
        if t == 8:
            break
    for k, v2 in pairs(["x", "y", "z"], [1.5, 2.5]):
        print(k, v2)
    for w in Bag(["p", "q"]).twice(2):
        print("bag", w)
    bag = Bag([1, 2])
    it = bag.each()
    print("bag next", next(it), next(it), next(it, 0))
    g = each([10, 20])
    print(next(g), next(g), next(g, -1))


if __name__ == "__main__":
    main()
