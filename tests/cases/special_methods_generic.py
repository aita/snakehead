"""Special methods of generic classes, values of a type parameter compared by their class's __eq__
and shown by a generic class's __repr__, and classes given where a Callable is expected."""

from collections.abc import Callable, Iterator
from dataclasses import dataclass


class P:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, P):
            return NotImplemented
        return self.n == other.n


@dataclass
class D:
    n: int
    s: str


class Box[T]:
    def __init__(self, xs: list[T]) -> None:
        self.xs = xs

    def __len__(self) -> int:
        return len(self.xs)

    def __getitem__(self, i: int) -> T:
        return self.xs[i]

    def __setitem__(self, i: int, x: T) -> None:
        self.xs[i] = x

    def __contains__(self, x: T) -> bool:
        return x in self.xs

    def __iter__(self) -> Iterator[T]:
        for x in self.xs:
            yield x

    def __repr__(self) -> str:
        return f"Box({self.xs!r})"

    def index(self, x: T) -> int:
        return self.xs.index(x)

    def count(self, x: T) -> int:
        return self.xs.count(x)

    def same(self, other: "Box[T]") -> bool:
        return self.xs == other.xs


class Table[K, V]:
    def __init__(self, make: Callable[[], V]) -> None:
        self.make = make
        self.d: dict[K, V] = {}

    def __getitem__(self, k: K) -> V:
        if k not in self.d:
            self.d[k] = self.make()
        return self.d[k]

    def __setitem__(self, k: K, v: V) -> None:
        self.d[k] = v

    def __repr__(self) -> str:
        return f"Table({self.d!r})"


def first[T](b: Box[T]) -> T:
    for x in b:
        return x
    raise ValueError("empty")


def main() -> None:
    ps = Box([P(1), P(2), P(2)])
    print(P(2) in ps, P(3) in ps, ps.index(P(2)), ps.count(P(2)), len(ps), ps[0].n, first(ps).n)
    ds = Box([D(1, "a"), D(2, "b")])
    print(ds, D(2, "b") in ds, ds.index(D(2, "b")), ds.same(Box([D(1, "a"), D(2, "b")])), [d.n for d in ds])
    print(Box(["x", "y"]), Box([Box([1]), Box([2, 3])]), Box([(1, 2.5)]))
    ns = Box([1, 2])
    ns[0] += 10
    print(ns, sum(ns), list(ns))
    fs: Table[str, Callable[[int], int]] = Table(lambda: lambda n: n + 1)
    print(fs["a"](1), len(fs.d))
    counts: Table[str, int] = Table(int)
    counts["a"] += 2
    lists: Table[str, list[int]] = Table(list)
    lists["a"].append(1)
    alias = lists["a"]
    lists["a"] += [2, 3]
    print(counts, lists, alias)
    make: Callable[[], str] = str
    convert: Callable[[int], str] = str
    print(repr(make()), convert(5))


main()
