# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""One name without a type (noise's q) beside code whose names all have types: what an ordinary module does with them, and dynamic code
where a value goes to an Any after that."""
import heapq
import random
from enum import Enum


def noise():
    q = 1
    print(q)
    q = "a"
    return q


class Colour(Enum):
    RED = 1
    BLUE = 2

    def twice(self):
        return self.value * 2


class Mixed(Enum):
    ONE = 1
    TWO = "two"


class Pair(Enum):
    A = (1, 2)

    def __init__(self, x, y):
        self.x = x
        self.y = y


def colours():
    total = 0
    for c in Colour:
        total += c.value
    c = Colour["BLUE"]
    print(total, c, c.name, c.value + 1, c.twice(), Colour(1) is Colour.RED, {Colour.RED: 5}[Colour.RED])
    print([m.value for m in Mixed], Pair.A.value, Pair.A.x + Pair.A.y)


class Job:
    def __init__(self, n):
        self.n = n

    def __eq__(self, o):
        return self.n == o.n

    def __lt__(self, o):
        return self.n < o.n


class Maybe:
    def __init__(self, n):
        self.n = n

    def __lt__(self, o):
        return NotImplemented if o is None else self.n < o.n


def less(a, b):
    try:
        return a < b
    except TypeError as e:
        return str(e)


def ordered():
    jobs = [Job(3), Job(1), Job(2)]
    heapq.heapify(jobs)
    heapq.heappush(jobs, Job(0))
    first = heapq.heappop(jobs)
    print(first.n, [j.n for j in sorted(jobs)], max(jobs).n, min(Job(5), Job(4)).n, Job(1) == Job(1))
    print(less(Maybe(1), Maybe(2)), less(Maybe(1), None))


class Countdown:
    def __init__(self, n):
        self.n = n

    def __iter__(self):
        i = self.n
        while i > 0:
            yield i
            i -= 1


def apply(g, x):
    return g(x)


def loops(a, b):
    total = 0
    for i, (x, y) in enumerate(zip(a, b)):
        total += i * x * y
    for x in Countdown(4):
        total += x
    add = lambda n: n + 1
    a[1:2] = [7, 8]
    v = 10
    f = lambda: sum(v for e in [a, b] for v in e)
    return total + apply(add, 3) + apply(lambda n: n * 2, 4) + f() + v


class Base:
    def __hash__(self):
        return 1


class NoHash(Base):
    def __eq__(self, o):
        return True


def hashes():
    for h in [Base(), NoHash()]:
        try:
            print(hash(h))
        except TypeError as e:
            print(e)


def given(xs):
    """typed values that go to an Any after all"""
    kept = [sorted(xs), 1.5, lambda n: n - 1]
    kept[0].append(9)
    print(kept[0], kept[2](5))
    d = {(1, 2): [(3, "x")]}
    print(d, d == {(1, 2): [(3, "x")]}, d.get((1, 2)))


random.seed(1)
colours()
ordered()
print(loops([1, 2, 3], [4, 5, 6]))
hashes()
given([3, 1, 2])
print(random.choice([5]), random.choice(range(7, 8)), noise())
