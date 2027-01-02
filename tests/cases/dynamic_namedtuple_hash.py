# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The hash of a namedtuple is that of the tuple of its fields, however its class and its fields are."""
import collections
import typing

Point = collections.namedtuple("Point", ["x", "y"])
Nothing = collections.namedtuple("Nothing", [])
Many = collections.namedtuple("Many", ["a", "b", "c", "d", "e"])


class Typed(typing.NamedTuple):
    n: int
    name: str
    pair: tuple[int, str]


class Below(Point):
    def total(self):
        return self.x + self.y


class Renamed(Point):
    @property
    def norm(self):
        return abs(self.x)


class Own(Point):
    def __hash__(self):
        return 7


class Key:
    def __init__(self, n):
        self.n = n

    def __hash__(self):
        if self.n < 0:
            raise ValueError("no hash of a negative key")
        return hash(("key", self.n))

    def __eq__(self, other):
        return isinstance(other, Key) and self.n == other.n


def same(x):
    return hash(x) == hash(tuple(x))


def refused(x):
    try:
        hash(x)
    except (TypeError, ValueError) as e:
        return f"{type(e).__name__}: {e}"
    return "hashed"


def main():
    print(same(Point(1, 2)), same(Nothing()), same(Many(1, "b", None, 2.5, (3, 4))), same(Typed(1 << 70, "n", (1, "p"))))
    print(same(Below(1, 2)), same(Renamed(-1, 2)), hash(Own(1, 2)), hash(Point(1, 2)) == hash(Below(1, 2)))
    nested = Point(Point(1, Many(1, 2, 3, 4, 5)), Below("a", Key(3)))
    print(same(nested), hash(nested) == hash(((1, (1, 2, 3, 4, 5)), ("a", Key(3)))))
    print(refused(Point(1, [])), refused(Point({}, 1)), refused(Point(Point(1, set()), 1)), refused(Point(1, Key(-1))))
    counts = {}
    for i in range(3000):
        k = Point(Point(i % 7, "k"), Below(i % 3, None))
        counts[k] = counts.get(k, 0) + 1
    print(len(counts), counts[(0, "k"), (0, None)], sum(counts.values()), Point(1, 2) in {(1, 2)}, (1, 2) in {Below(1, 2)})


main()
