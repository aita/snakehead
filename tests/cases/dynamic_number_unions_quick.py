# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Names that hold an int or a float: lists of both under one name, and methods whose quick way takes them (lower/twin.ml)."""
import math


class Vec:
    def __init__(self, x, y):
        self.x = x
        self.y = y

    def dot(self, o):
        return self.x * o.x + self.y * o.y

    def scale(self, k):
        return Vec(k * self.x, k * self.y)

    def minus(self, o):
        return Vec(self.x - o.x, self.y - o.y)

    def size(self):
        return math.sqrt(self.dot(self))

    def unit(self):
        return self.scale(1.0 / self.size())


class Ball:
    def __init__(self, at, r):
        self.at = at
        self.r = r

    def hit(self, o, d):
        c = self.at.minus(o)
        v = c.dot(d)
        q = self.r * self.r - (c.dot(c) - v * v)
        if q < 0:
            return None
        return v - math.sqrt(q)


class Wall:
    def __init__(self, n):
        self.n = n

    def hit(self, o, d):
        v = d.dot(self.n)
        if v:
            return 1 / -v
        return None


class Scene:
    def __init__(self):
        self.things = [(Ball(Vec(1, 2), 3), "ball"), (Wall(Vec(0, 1)), "wall"), (Ball(Vec(0.5, 9), 0.25), "small")]

    def clear(self, o, to):
        for thing, name in self.things:
            t = thing.hit(o, to.minus(o).unit())
            if t is not None and t > 0.001:
                return name
        return "nothing"


def shown(v):
    return repr(v.x), repr(v.y)


def attempt(f):
    try:
        return f()
    except (ZeroDivisionError, OverflowError, TypeError) as e:
        return type(e).__name__, str(e)


def weights(n):
    u = [1] * n
    for _ in range(3):
        u = [sum(a * 0.5 for a in u) + i for i in range(n)]
    return u, [type(x).__name__ for x in [1] * 2]


def total(xs):
    s = 0
    for x in xs:
        s += x * 2
    return s


def main():
    big = 2 ** 70
    print(shown(Vec(1, 2).scale(3)), shown(Vec(1, 2).scale(0.5)), Vec(3, 4).dot(Vec(1, 1)), Vec(3, 4).size())
    print(shown(Vec(big, 1).minus(Vec(1, 0.5))), Vec(big, 0).dot(Vec(1, 1)), shown(Vec(0, -0.0).scale(-1)))
    print(attempt(lambda: Vec(0, 0).unit()), attempt(lambda: Vec(1e200, big).size()))
    s = Scene()
    print([s.clear(Vec(0, 0), Vec(x, y)) for x, y in ((1, 2), (0, -1), (-3, 0.5), (5.5, -2), (1, 0))])
    print(weights(4))
    print(total([1, 2, 3]), total([1, 2.5]), total([big, 1]), total([]))


main()
