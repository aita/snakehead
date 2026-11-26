"""Generic classes: == on generic dataclasses, frozen generic dataclasses (and frozen
dataclasses with reference fields), and closures in generic methods and in methods of generic
classes."""

from collections.abc import Callable
from dataclasses import dataclass


@dataclass
class Pair[A, B]:
    first: A
    second: B


@dataclass(frozen=True)
class Point[T]:
    x: T
    y: T


@dataclass
class Leaf:
    name: str


@dataclass(frozen=True)
class Branch:
    label: str
    leaves: list[Leaf]


class Holder:
    def __init__(self) -> None:
        self.n = 1

    def apply[T](self, x: T) -> T:
        def same() -> T:
            return x
        return same()

    def maker[T](self, x: T) -> Callable[[], list[T]]:
        return lambda: [x, x]

    def counted[T](self, xs: list[T]) -> int:
        def bump() -> None:
            self.n += len(xs)
        bump()
        return self.n


class Box[T]:
    def __init__(self, item: T) -> None:
        self.item = item

    def getter(self) -> Callable[[], T]:
        return lambda: self.item

    def pair_with[U](self, other: U) -> Callable[[], tuple[T, U]]:
        def both() -> tuple[T, U]:
            return (self.item, other)
        return both


def main() -> None:
    a = Pair(1, "a")
    print(a == Pair(1, "a"), a == Pair(2, "a"), a != Pair(1, "b"))
    nested = Pair([1, 2], Pair("x", 2.5))
    print(nested == Pair([1, 2], Pair("x", 2.5)), nested == Pair([1], Pair("x", 2.5)))
    p = Point(1.5, 2.5)
    print(p, p == Point(1.5, 2.5), p.x + p.y)
    q = Point("a", "b")
    print(q, q.y)
    br = Branch("top", [Leaf("l1")])
    br.leaves.append(Leaf("l2"))
    print(br, br == Branch("top", [Leaf("l1"), Leaf("l2")]))
    h = Holder()
    print(h.apply(3), h.apply("s"), h.maker(2.5)(), h.counted([1, 2, 3]), h.counted(["a"]))
    b = Box("x")
    g = b.getter()
    b.item = "y"
    print(g(), b.pair_with(3)())


if __name__ == "__main__":
    main()
