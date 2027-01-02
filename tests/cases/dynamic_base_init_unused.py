# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A subclass whose __init__ does not call its base's: it assigns the fields itself, first, late or never.
from array import array


class Grid(object):
    def __init__(self, w, h):
        self.w = w
        self.h = h
        self.data = array("d", [0]) * (w * h)

    def at(self, x, y):
        if 0 <= x < self.w and 0 <= y < self.h:
            return y * self.w + x
        raise IndexError

    def __getitem__(self, xy):
        (x, y) = xy
        return self.data[self.at(x, y)]

    def __setitem__(self, xy, v):
        (x, y) = xy
        self.data[self.at(x, y)] = v

    def size(self):
        return self.w * self.h


class Rows(Grid):
    def __init__(self, w, h):
        self.w = w
        self.h = h
        self.data = [array("d", [0]) * w for _ in range(h)]
        self.fill(0.25)

    def fill(self, v):
        for r in self.data:
            for i in range(self.w):
                r[i] = v

    def __getitem__(self, y):
        return self.data[y]


g = Grid(3, 2)
g[2, 1] = 1.5
g[0, 0] = 2
print(g[2, 1], g[0, 0], g[1, 1], g.size(), Rows(3, 2)[1][2], Rows(2, 2).size())
for xy in ((3, 0), (0, 2), (-1, 0)):
    try:
        g[xy]
    except IndexError as e:
        print("IndexError", repr(e))


class Shape(object):
    def __init__(self, n):
        self.n = n
        self.name = "shape"

    def show(self):
        return "%s %s" % (self.name, self.n)


class Half(Shape):
    def __init__(self, n):
        self.n = n


class Early(Shape):
    def __init__(self, n):
        self.n = n
        self.seen = self.look()
        self.name = "early"

    def look(self):
        try:
            return self.show()
        except AttributeError as e:
            return str(e)


class Some(Shape):
    def __init__(self, n):
        self.n = n
        if n:
            self.name = "some"


print(Shape(1).show(), Early(2).seen, Early(2).show(), Some(1).show())
for s in (Half(3), Some(0)):
    try:
        print(s.show())
    except AttributeError as e:
        print("AttributeError", e)
