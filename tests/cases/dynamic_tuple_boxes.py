# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Nothing here asks which object a tuple is, so one with a type may go where any value does.
class Place:
    def __init__(self, pos):
        self.pos = pos


def pick(k, a, b):
    return a if k else b


p = (1, 2)
b = Place(p)
c = Place("s")
xs = [p, "x"]
nan = (float("nan"), 1)
ys = [nan, "x"]
print(b.pos == p, xs, pick(0, p, "z"), c.pos)
print(pick(1, p, "z"), p in xs, xs.index(p), {p: 1}[xs[0]], nan in ys, hash(xs[0]) == hash(p))
print(b.pos is None, xs[1] is not None)
xs[0] += (3,)
print(xs, p)


def rows(n: int) -> list[tuple[int, ...]]:
    return [(1, 2), (n,)]


def same(x):
    return x


print(same(rows(3)), same(None), [t for t in same(rows(4))], {"a": rows(5)}, [rows(6), "x"])
