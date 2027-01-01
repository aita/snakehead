# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Lists of tuples in dynamic code: comprehensions and annotated lists as values, returned, held in
# a field, in another container, and changed after.
def f(px, py):
    spots = [(px, py, a) for a in (0, 90)]
    return spots


def pairs(xs):
    return [(i, x) for i, x in enumerate(xs)]


def lit(a):
    v = [(a, 1), (2, a)]
    v.append((a, a, a))
    return v


def nested(a):
    return [((a, 1), "x", [a]) for _ in range(2)]


def lists(a):
    return [[a, i] for i in range(2)]


def lol(a):
    return [[(a, i), (i, a)] for i in range(2)]


def tup(a):
    return ([(a, 1)], a)


def keyed(a):
    return {k: (k, a) for k in range(2)}


def dl(a):
    return {k: [(k, a)] for k in range(2)}


def sets(a):
    return {(a, k) for k in range(1)}


def default():
    return [("a b".split(), 1) for _ in range(1)]


def typed(n: int):
    xs = [i for i in range(n)]
    ys: list[tuple[int, str]] = [(i, "x") for i in range(n)]
    zs = [(xs, n, None, 1.5, True)]
    return (ys, zs)


class Q:
    def __init__(self, a):
        self.items = [(a, i) for i in range(2)]

    def add(self, x):
        self.items.append((x, x))


for r in [f(1, 2), pairs("ab"), lit(5), nested(1.5), lists(3), lol("z"), tup(1), keyed(2), dl(4), sets(9), default(), typed(2)]:
    print(r)
q = Q(3)
q.add("s")
print(q.items, sorted(q.items[:2]), (3, 1) in q.items)
s = f(1, 2)
s[0] = (0, 0)
s.append(None)
for x in s:
    print(x)


def annotated(n: int):
    ys: list[tuple[int, int]] = [(i, i) for i in range(n)]
    fs: list[tuple[float, bool]] = [(i / 2, i == 1) for i in range(n)]
    return [ys, n, fs, (ys, fs)]


print(annotated(2))
