# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The hash of a namedtuple that may keep it, as CPython 3.14 keeps a tuple's: asked for again it is the same, and a copy with other items has its own."""
import collections
import copy

Point = collections.namedtuple("Point", "x y")
Other = collections.namedtuple("Other", "x y")


class Below(Point):
    pass


class Counted:
    asked = 0

    def __init__(self, n):
        self.n = n

    def __hash__(self):
        Counted.asked += 1
        return self.n

    def __eq__(self, other):
        return self.n == other.n


class Key:
    def __init__(self, n):
        self.n = n

    def __hash__(self):
        return self.n

    def __eq__(self, other):
        return isinstance(other, Key) and self.n == other.n

    def __deepcopy__(self, memo):
        return Key(self.n + 1)


class Late:
    ready = False

    def __hash__(self):
        if not Late.ready:
            raise ValueError("not yet")
        return 5


def main():
    p = Point(Counted(4), 2)
    first = hash(p)
    print(first == hash(p), first == hash((Counted(4), 2)))
    counts = {p: 1}
    print(counts[p], p in counts, Point(Counted(4), 2) in counts, Counted.asked > 0)
    q = Point(1, Point(2, 3))
    print(hash(q) == hash((1, (2, 3))), hash(q) == hash(Other(1, Other(2, 3))), hash(Below(1, 2)) == hash((1, 2)))
    r = q._replace(x=9)
    print(hash(r) == hash((9, (2, 3))), hash(q) == hash((1, (2, 3))), hash(copy.copy(q)) == hash(q))
    k = Point(Key(1), "k")
    print(hash(k) == hash((Key(1), "k")))
    c = copy.deepcopy(k)
    print(c.x.n, hash(c) == hash((Key(2), "k")), hash(k) == hash((Key(1), "k")), c == k)
    late = Point(Late(), 0)
    for i in range(2):
        try:
            print(hash(late) == hash((late.x, 0)))
        except ValueError as e:
            print(e)
        Late.ready = True
    zero = Point(None, None)
    print(hash(zero) == hash((None, None)), {zero: 1}[(None, None)], {(None, None): 2}[zero])
    seen = {}
    for i in range(500):
        s = Point(Below(i % 7, "a"), Point(i % 3, None))
        seen[s] = seen.get(s, 0) + 1
    print(len(seen), sorted([(k.x.x, k.y.x, n) for k, n in seen.items()])[:3])


main()
