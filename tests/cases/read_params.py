# SPDX-License-Identifier: MIT
# Parameters of Iterable, Sequence and Mapping, and type parameters bound by them: what the body does is what CPython does
# with the type given, a list read twice included; an override is written for the same types.
from collections.abc import Callable, Iterable, Iterator, Mapping, Sequence

from snakehead.types import Ordered


def total(xs: Iterable[int]) -> int:
    n = 0
    for x in xs:
        n += x
    return n


def spread(xs: Iterable[int]) -> tuple[int, int]:
    lo = min(xs)
    return lo, sum(xs)


def mean(xs: Iterable[float]) -> float:
    xs = list(xs)
    return sum(xs, 0.0) / len(xs)


def first[T](xs: Iterable[T], default: T) -> T:
    for x in xs:
        return x
    return default


def pairs[S, T](xs: Iterable[S], ys: Iterable[T]) -> list[tuple[S, T]]:
    return list(zip(xs, ys))


def middle[T: Ordered](xs: Sequence[T]) -> T:
    s = sorted(xs)
    return s[len(s) // 2]


def ends[T](xs: Sequence[T]) -> tuple[T, T]:
    return xs[0], xs[-1]


def tail[S: Sequence[int]](xs: S) -> S:
    kept: S = xs
    return kept


def swapped[K, V](d: Mapping[K, V]) -> list[tuple[V, K]]:
    return [(v, k) for k, v in d.items()]


def price(d: Mapping[str, int], name: str) -> int:
    return d[name] if name in d else d.get("other", 0)


def maybe(xs: Iterable[int] | None = None) -> int:
    return -1 if xs is None else sum(xs)


def words(xs: Iterable[str], sep: str = "-") -> str:
    return sep.join(xs)


def doubled(xs: Iterable[int]) -> Iterator[int]:
    for x in xs:
        yield 2 * x


def count(xs: Iterable[int], keep: Callable[[int], bool]) -> int:
    return sum(1 for x in xs if keep(x))


class Bag:
    def __init__(self) -> None:
        self.items: list[int] = []

    def add_all(self, xs: Iterable[int]) -> "Bag":
        self.items.extend(xs)
        return self

    def has_all(self, xs: Sequence[int]) -> bool:
        return all(x in self.items for x in xs) and len(xs) <= len(self.items)


class Loud(Bag):
    def add_all(self, xs: Iterable[int]) -> "Bag":
        print("adding")
        return super().add_all(xs)


def numbers() -> Iterator[int]:
    yield 5
    yield 6


d = {1: "one", 2: "two"}
print(
    total([1, 2]),
    total((3, 4)),
    total(numbers()),
    total(range(5)),
    total(d),
    total(d.keys()),
    total([]),
)
print(spread([3, 1]), spread((4, 2)), mean([1.0, 2.0]), mean((1.5,)))
print(
    first("xyz", "none"),
    first([1], 0),
    first((2.5,), 0.0),
    first(d.values(), ""),
    first({"k": 1}, "z"),
)
print(pairs([1, 2], "ab"), pairs((1, 2), [True, False]), pairs(range(2), numbers()))
print(middle([3, 1, 2]), middle(("b", "a", "c")), ends([1, 2, 3]), ends((1.5, 2.5)))
print(
    tail([1, 2]),
    tail((1, 2, 3)),
    swapped({"a": 1}),
    price({"x": 3, "other": 9}, "x"),
    price({"other": 9}, "y"),
)
print(
    maybe(),
    maybe([1, 2]),
    maybe((5,)),
    maybe(range(4)),
    words("abc"),
    words(["x", "y"], sep="+"),
    words(xs=("p", "q")),
)
print(
    list(doubled([1, 2])),
    list(doubled((3,))),
    list(doubled(doubled(range(3)))),
    count(range(10), lambda n: n % 3 == 0),
)
b = Bag().add_all([1, 2]).add_all((3,)).add_all(range(4, 6))
print(b.items, b.has_all((1, 5)), b.has_all([7]), Loud().add_all((1, 2)).items)
