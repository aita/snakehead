# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What keeps its types in dynamic code: the index of a class's own __getitem__ and __setitem__, the parameters of a function and of a
# class that are values in a table, and the names of a loop over zip() of lists (tests/checks/inferred).
from array import array


class Grid(object):
    def __init__(self, w, h):
        self.w = w
        self.rows = [array("d", [0]) * w for y in range(h)]

    def __getitem__(self, at):
        x, y = at
        return self.rows[y][x]

    def __setitem__(self, at, v):
        x, y = at
        self.rows[y][x] = v

    def copy_from(self, other):
        for a, b in zip(self.rows, other.rows):
            a[:] = b


def run(n, scale):
    g = Grid(n, 2)
    h = Grid(n, 2)
    for x in range(n):
        g[x, 1] = x * scale
    h.copy_from(g)
    return h[n - 1, 1] + h[0, 0]


def pairs(xs, ys):
    n = 0
    for x, y in zip(xs, ys):
        n += x * len(y)
        xs[-1] = 10
    return n


TABLE = {"run": (run, 3, 0.5), "grid": (Grid, 2, 2)}
print(run(3, 0.5), run(4, 1.5), pairs([1, 2, 3], ["a", "bb", "ccc", "d"]))
print(len(TABLE), sorted(TABLE))
