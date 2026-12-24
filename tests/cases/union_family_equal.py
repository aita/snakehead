# SPDX-License-Identifier: MIT
# ==, !=, `in`, dict keys and set elements of a union of classes that share a base's __eq__: the base's
# method is asked, or a class's own, whichever member each object is.


class Address:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, Address):
            return NotImplemented
        return self.n == other.n

    def __hash__(self) -> int:
        return hash(self.n)


class V4(Address):
    pass


class V6(Address):
    def __eq__(self, other: object) -> bool:
        if not isinstance(other, V6):
            return False
        print("V6 asked", end=" ")
        return self.n == other.n

    def __hash__(self) -> int:
        return hash(self.n)


class Named(Address):
    pass


def make(kind: int, n: int) -> V4 | V6 | Named:
    if kind == 4:
        return V4(n)
    return V6(n) if kind == 6 else Named(n)


def maybe(kind: int, n: int) -> V4 | Named | None:
    if kind == 0:
        return None
    return V4(n) if kind == 4 else Named(n)


def main() -> None:
    for a, b in [(4, 4), (4, 5), (5, 4), (4, 6), (6, 4), (6, 6)]:
        print(a, b, make(a, 1) == make(b, 1), make(a, 1) != make(b, 1), make(a, 1) == make(b, 2))
    x = make(4, 3)
    print(x == V4(3), Named(3) == x, x == x, x == Address(3))
    for a, b in [(0, 0), (0, 4), (4, 0), (4, 5), (5, 5)]:
        print(maybe(a, 1) == maybe(b, 1), maybe(a, 1) != maybe(b, 1), end="; ")
    print()
    seen: dict[V4 | V6 | Named, str] = {make(4, 1): "four"}
    seen[make(5, 1)] = "same"
    seen[make(5, 2)] = "other"
    print(len(seen), seen[make(4, 1)], seen.get(make(4, 2)), make(4, 7) in seen)
    print(len({make(4, 1), make(5, 1), make(5, 9)}))
    xs = [make(4, 1), make(5, 2)]
    ys = [make(5, 1), make(4, 2)]
    print(xs == ys, make(5, 1) in xs, xs.index(make(4, 2)), xs.count(make(4, 1)))


main()
