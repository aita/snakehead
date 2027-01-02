# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Loops that add up in a local, index by an array of ints or store into a row of a list of arrays (docs/design/quick-loops.md)."""
from array import array


class Rows(object):
    def __init__(self, n):
        self.data = [array("d", [i + j * 0.5 for i in range(n)]) for j in range(n)]

    def __getitem__(self, i):
        if isinstance(i, tuple):
            return self.data[i[1]][i[0]]
        else:
            return self.data[i]

    def __setitem__(self, i, v):
        if isinstance(i, tuple):
            self.data[i[1]][i[0]] = v
        else:
            self.data[i] = v


def step(a, ii, j, n):
    for jj in range(j + 1, n):
        a[ii][jj] -= a[ii][j] * a[j][jj]


def dot(x, col, val, lo, hi):
    total = 0.5
    try:
        for i in range(lo, hi):
            total += x[col[i]] * val[i]
    except IndexError as e:
        print("IndexError", e)
    return total


r = Rows(4)
step(r, 1, 0, 4)
print([list(row) for row in r.data])
r[3] = r[2]
r[1, 2] = 7.0
step(r, 3, 2, 4)
step(r, 2, 2, 4)
print([list(row) for row in r.data])
for ii, j, n in ((1, 0, 5), (9, 0, 4), (-1, 0, 4), (1, -3, 3)):
    try:
        step(r, ii, j, n)
    except IndexError as e:
        print("IndexError", e)
print([list(row) for row in r.data])
x, val = array("d", [1, 2, 3]), array("d", [4, 5, 6, 7])
for col in (array("i", [2, 0, 1]), array("b", [-1, 1, -3]), array("Q", [1, 1, 2]), array("i", [0, 5, 1]), array("Q", [0, (1 << 64) - 1])):
    print(dot(x, col, val, 0, 3), dot(x, col, val, 2, 2), dot(x, col, val, -2, 1))
print(dot(x, array("i", [0, 1, 2, 0]), array("f", [0.1, 0.2, 0.3, 0.4]), 0, 4), dot(x, array("i", [0]), x, 1 << 70, (1 << 70) + 1))
