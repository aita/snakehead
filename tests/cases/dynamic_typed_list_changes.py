# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Slices, insertions and removals of lists whose element type is written, by dynamic code."""


class T:
    def __init__(self):
        self.xs: list[int] = [1, 2, 3, 4, 5, 6]
        self.fs: list[float] = [0.5, 1.5]
        self.ps: list[tuple[int, str]] = [(1, "a"), (2, "b"), (3, "c")]


class I:
    def __index__(self):
        return 1


def tries(f, *a):
    try:
        print(f(*a))
    except Exception as e:
        print(type(e).__name__, e)


def change(l, n):
    l[1:3] = [n]
    print(l)
    l[::2] = [n] * len(l[::2])
    print(l)
    l[len(l) :] = l
    print(l)
    l[0:0] = (n, n)
    l[-1:] = iter([n, n + 1])
    print(l)
    del l[::2]
    print(l)
    del l[1:2]
    del l[-1]
    print(l)
    l.insert(-100, n)
    l.insert(100, n)
    l.insert(-1, n)
    l.insert(I(), n)
    print(l, l.pop(), l.pop(0), l.pop(-1), l.pop(I()), l)
    l.extend(l)
    l.extend((n, n))
    l.extend(x for x in [n])
    l.extend({n: 1})
    l += l
    l += (n,)
    print(l)
    tries(l.pop, 99)
    tries(l.pop, -99)
    tries(l.pop, "a")
    tries(l.insert, None, 1)
    l.clear()
    print(l)
    tries(l.pop)


def steps(l):
    l[::2] = [1]


def ends(l):
    print(l.pop(), l)
    del l[0]
    print(l)
    l.clear()
    print(l)


t = T()
xs = t.xs
change(t.xs, 7)
change(t.fs, 2.5)
print(t.xs is xs)
t.xs.extend([1, 2, 3, 4])
tries(steps, t.xs)
ends(t.ps)
print(t.ps, t.xs)
