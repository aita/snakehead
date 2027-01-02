# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Classes with __slots__ that are constants: the flow of types follows their objects. And names that are a built-in's too, as locals.
from math import sqrt


class Point(object):
    __slots__ = ("x", "y")

    def __init__(self, i):
        self.x = x = sqrt(i)
        self.y = x * 2

    def most(self, other):
        self.x = self.x if self.x > other.x else other.x
        return self


class Named(Point):
    __slots__ = "name"

    def __init__(self, i, name):
        super().__init__(i)
        self.name = name


class Listed:
    __slots__ = ["a", "b"]

    def __init__(self):
        self.a = 1


def tries(f):
    try:
        return f()
    except (AttributeError, TypeError) as e:
        return type(e).__name__


def walk(dirs):
    out = []
    for dir in dirs:
        out.append(dir.x + 1)
    vars = [globals for globals in (1, 2, 3)]
    return out, vars, (lambda locals: locals * 2)(4)


points = [None] * 4
for i in range(4):
    points[i] = Point(i * i)
p = points[0]
for q in points[1:]:
    p = p.most(q)
print(p.x, p.y, p is points[0])
n = Named(4, "four")
print(n.x + 1, n.name, n.most(Point(9)).x, isinstance(n, Point))
c = Listed()
print(c.a, tries(lambda: c.b), tries(lambda: c.zz))
c.b = "set"
print(c.b, Listed.__slots__, Point.__slots__, Named.__slots__)
print(walk([Point(4), Point(16)]))
