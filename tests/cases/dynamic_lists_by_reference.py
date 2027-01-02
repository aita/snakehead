# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Lists whose element type is written, held by dynamic code by reference: a change through any name
reaches the one list."""


class C:
    def __init__(self, n):
        self.n = n

    def __repr__(self):
        return "C%r" % self.n


class T:
    def __init__(self):
        self.xs: list[int] = [3, 1, 2]
        self.fs: list[float] = [0.5]
        self.ss: list[str] = ["a"]
        self.cs: list[C] = [C(1)]
        self.os: list[C | None] = [None]


def grow(l, v):
    l.append(v)
    return l


def all_ways(l, v):
    l[0] = v
    l.insert(1, v)
    l.extend([v, v])
    l += [v]
    l[1:2] = [v, v]
    del l[0]
    l.pop()
    l.pop(0)
    l.reverse()
    print(len(l), l[0], l[-1], v in l, l.count(v), l.index(v), l == list(l), l)


def bad(f, *a):
    try:
        f(*a)
        print("no error")
    except TypeError as e:
        print("TypeError")


def main():
    t = T()
    xs: list[int] = [1, 2]
    r = grow(xs, 7)
    print(xs, r, r is xs, id(r) == id(xs))
    xs.append(8)
    print(r, len(r))
    grow(t.xs, 9)
    print(t.xs)
    all_ways(t.xs, 5)
    print(t.xs)
    all_ways(t.fs, 1.5)
    all_ways(t.ss, "q")
    c = C(3)
    all_ways(t.cs, c)
    print(t.cs, t.cs[0] is c)
    grow(t.os, None)
    grow(t.os, c)
    print(t.os)

    def srt(l):
        l.sort()
        l.sort(key=lambda v: -v)

    srt(t.xs)
    print(t.xs)

    def walk(l):
        n = 0
        for v in l:
            n += v
            if len(l) < 9:
                l.append(1)
        return n

    print(walk(t.xs), t.xs)

    def back(l):
        return (
            [v for v in reversed(l)],
            sum(l),
            max(l),
            sorted(l),
            l + [1],
            [0] + l,
            l * 2,
            l[1:3],
            tuple(l),
            list(enumerate(l))[:2],
        )

    print(back(xs))

    def clear(l):
        l.clear()
        l *= 2

    clear(xs)
    print(xs)


main()


# lists made here take any value, whatever their first items are
def pairs(xs):
    return [(i, x) for i, x in enumerate(xs)]


def ints(n):
    return [i for i in range(n)]


class Q:
    def __init__(self, a):
        self.items = [(a, i) for i in range(2)]

    def add(self, x):
        self.items.append(x)


p = pairs("ab")
p.append(3)
n = ints(3)
n.append("x")
q = Q(1)
q.add(7)
q.items[0] = None
print(p, n, q.items)
