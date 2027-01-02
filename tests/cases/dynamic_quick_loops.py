# SPDX-License-Identifier: MIT
# snakehead: mode=python
# The quick copy of a loop (docs/design/quick-loops.md) in code without hints: a store that takes any value, a class below that has
# a store of its own, and one that leaves out its base's __init__.
from array import array


class Grid(object):
    def __init__(self, w, h, data=None):
        self.width = w
        self.height = h
        self.data = array("d", [0]) * (w * h)
        if data is not None:
            self.setup(data)

    def _idx(self, x, y):
        if 0 <= x < self.width and 0 <= y < self.height:
            return y * self.width + x
        raise IndexError

    def __getitem__(self, x_y):
        (x, y) = x_y
        return self.data[self._idx(x, y)]

    def __setitem__(self, x_y, val):
        (x, y) = x_y
        self.data[self._idx(x, y)] = val

    def setup(self, data):
        for y in range(self.height):
            for x in range(self.width):
                self[x, y] = data[y][x]
        return self


class Rows(Grid):
    def __init__(self, w, h, data=None):
        self.width = w
        self.height = h
        self.data = array("d", [0]) * (w * h)
        self.stores = 0
        if data is not None:
            self.setup(data)

    def __setitem__(self, x_y, val):
        (x, y) = x_y
        self.stores += 1
        self.data[self._idx(x, y)] = val


def relax(omega, g, cycles):
    for p in range(cycles):
        for y in range(1, g.height - 1):
            for x in range(1, g.width - 1):
                g[x, y] = (omega * 0.25 * (g[x, y - 1] + g[x, y + 1] + g[x - 1, y] + g[x + 1, y]) + (1.0 - omega) * g[x, y])


def past(g, k):
    for x in range(1, g.width + 1):
        g[x, 1] = g[x - 1, 1] * k


def shown(g):
    return [round(v, 6) for v in g.data]


# (an int, a bool and a float: each is stored as a float)
rows = [[1, 2.5, True, 4], [0, 0.5, 7, 2], [3, 1, 1.25, False], [9, 8.5, 1, 0]]
g = Grid(4, 4, rows)
relax(1.25, g, 3)
print(shown(g))
r = Rows(4, 4, rows)
relax(1.25, r, 3)
print(shown(r), r.stores)
for o in (g, r):
    try:
        past(o, 0.5)
    except IndexError as e:
        print("IndexError", e, shown(o))
try:
    Grid(2, 2, [[1.0, "a"], [0, 0]])
except TypeError:
    print("TypeError")
