# SPDX-License-Identifier: MIT
"""Typed code uses a module in python mode: what it gets has the types that the hints there say, and is tested as it comes."""
import loose
from loose import Counter, count
from strict import Point


class Twice(Counter):
    def twice(self) -> int:
        return self.add(1) + self.add()


def total(c: Counter) -> int:
    return c.n + count()


def summed(d: dict[str, int]) -> int:
    d["sum"] = sum(d.values())
    return d["sum"]


def main() -> None:
    x: float = loose.scale(1.5)
    print(x + 0.5, loose.scale(3.0, 0.5))
    print(count() + 1, count(3) * 2)
    f = loose.first([4, 5])
    if f is not None:
        print(f + 1)
    print(loose.first([]))
    e = loose.either(0)
    print(len(e) if isinstance(e, str) else e + 1)
    print(loose.words("a b c")[1].upper(), len(loose.words("")))
    a, b = loose.pair(Point(3))
    print(a + 1, b)
    d = loose.table(3)
    print(d["2"] + 1, sorted(d))
    n = loose.counts(0)
    n["z"] = 4
    print(n["a"] + 1, summed(n), n, [k * v for k, v in n.items()])
    c = Counter(4)
    print(c.add() + 1, c.add(3), c.n, c.half + 0.25, c.last)
    last = c.last
    if last is not None:
        print(last + "!")
    c.n = 20
    print(total(c), c.same(c.copy()), c.copy().add(1))
    t = Twice(1)
    print(t.twice(), t.n, len(t.seen))
    print(loose.LIMIT + 1, loose.name)
    take = [loose.first, lambda xs: 9]
    print([f([5, 6]) for f in take], sorted(["b c", "a"], key=loose.words))


main()
