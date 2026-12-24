# SPDX-License-Identifier: MIT
# sorted(), sort(), min() and max() of a type parameter bound by snakehead.types.Ordered, given classes of the program
# beside the built-in types: through another generic, in a generic class and one below it, with a method that raises.
from dataclasses import dataclass
from snakehead.types import Ordered


class V:
    def __init__(self, n: int, tag: str = "") -> None:
        self.n = n
        self.tag = tag

    def __lt__(self, other: "V") -> bool:
        return self.n < other.n

    def __le__(self, other: "V") -> bool:
        return self.n <= other.n

    def __gt__(self, other: "V") -> bool:
        return self.n > other.n

    def __ge__(self, other: "V") -> bool:
        return self.n >= other.n


class Loud(V):
    def __gt__(self, other: V) -> bool:
        print("Loud.gt", self.tag, other.tag)
        return self.n > other.n


class Bad(V):
    def __lt__(self, other: V) -> bool:
        raise ValueError(f"bad {self.n}")


@dataclass(order=True)
class D:
    a: int
    b: str


def middle[T: Ordered](xs: list[T]) -> T:
    return sorted(xs)[len(xs) // 2]


def outer[T: Ordered](xs: list[T]) -> T:
    return middle(xs)


def ends[T: Ordered](xs: list[T]) -> tuple[T, T]:
    return min(xs), max(xs)


def larger[T: Ordered](a: T, b: T) -> T:
    return max(a, b)


def least[T: Ordered](xs: list[T], other: T) -> T:
    return min(xs, default=other)


def down[T: Ordered](xs: list[T]) -> None:
    xs.sort(reverse=True)


def only_ints[T: Ordered](xs: list[T]) -> list[T]:
    return sorted(xs, reverse=True)


class Bag[T: Ordered]:
    def __init__(self) -> None:
        self.xs: list[T] = []

    def add(self, x: T) -> None:
        self.xs.append(x)

    def take(self) -> list[T]:
        self.xs.sort()
        return self.xs

    def top(self) -> T:
        return max(self.xs)


class SubBag[T: Ordered](Bag[T]):
    def low(self) -> T:
        return min(self.xs)


vs = [V(3, "c"), V(1, "a"), V(3, "d"), V(2, "b"), Loud(3, "l"), V(1, "z")]
print(
    outer([3, 1, 2]),
    outer(vs).tag,
    outer(["b", "a"]),
    outer([D(1, "x"), D(0, "y"), D(1, "a")]),
)
lo, hi = ends(vs)
print(
    lo.tag,
    hi.tag,
    ends([2.5, 1.5]),
    larger(V(1, "p"), V(1, "q")).tag,
    larger(4, 5),
    larger("a", "b"),
)
print(least(vs[:0], V(9, "dflt")).tag, least([1, 0], 7), least(vs, vs[0]).tag)
down(vs)
print([v.tag for v in vs], only_ints([1, 3, 2]), only_ints([(1, "a"), (2, "b")]))
ns = [1, 5, 3]
down(ns)
print(ns)
b = SubBag[V]()
for v in vs:
    b.add(v)
print(b.low().tag, [v.tag for v in b.take()], b.top().tag)
try:
    middle([V(1), Bad(2), Bad(3)])
except ValueError as e:
    print("ValueError", e)
try:
    empty: list[V] = []
    ends(empty)
except ValueError as e:
    print("ValueError", e)
