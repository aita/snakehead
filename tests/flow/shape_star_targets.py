# SPDX-License-Identifier: MIT
# What `f, *args = entry` leaves, spread into a call: each function gets the items of its own entry. No hints (flow_test.py):
# holds: smooth n = int
# holds: smooth make = type
# holds: smooth g = Grid
# holds: scale x = float
# holds: scale by = int
# holds: words text = str
# holds: words sep = str
# holds: kept x = float,int
# holds: main args = list
# holds: ends first = int
# holds: ends last = str


class Grid:
    def __init__(self, n, data=None):
        self.cells = [0.5] * n
        if data is not None:
            self.fill(data)

    def fill(self, data):
        for i in range(len(self.cells)):
            self.cells[i] = data[i]


def smooth(loops, n, make):
    g = make(n)
    for i in range(1, n - 1):
        g.cells[i] = (g.cells[i - 1] + g.cells[i + 1]) / 2
    return g.cells[n // 2] * loops


def scale(loops, x, by):
    return x * by + loops


def words(loops, text, sep):
    return text.split(sep) * loops


def kept(x):
    return x


def ends(t):
    first, *middle, last = t
    return last * first, middle


TABLE = {"smooth": (smooth, 9, Grid), "scale": (scale, 1.5, 2), "words": (words, "a b c", " ")}


def main():
    for name in ("smooth", "scale", "words"):
        func, *args = TABLE[name]
        print(func(2, *args), func(3, *args))
    a, *rest = (1, 2, 2.5)
    rest.append(4)
    print([kept(x) for x in rest], a)
    print(ends((2, 0.5, None, "ab")))


main()
