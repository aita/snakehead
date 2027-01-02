# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A table of functions that nothing reads leaves the types of what it names alone (Unreached.tables); one that is read does not."""


class Grid:
    def __init__(self, w, h):
        self.width = w
        self.cells = [0.5] * (w * h)

    def __getitem__(self, x_y):
        x, y = x_y
        return self.cells[y * self.width + x]


class Named(Grid):
    def __init__(self, w, h):
        self.width = w
        self.cells = {}

    def __getitem__(self, name):
        return self.cells.get(name, "nothing")


def total(n, make):
    g = make(n, n)
    return sum(g[i, i] for i in range(n))


def names(n):
    return Named(n, n)["a"]


def twice(x):
    return x * 2


BENCHMARKS = {
    "total": (total, 100, Grid),
    "names": (names, 50 * 1000),
}
ALSO = [twice, -1, ("x", names)]
READ = (twice, names)


def read(k, x):
    return READ[k](x)


def main():
    print(total(4, Grid))
    print(read(0, 3), read(0, "ab"), read(1, 2), read(0, [1.5]))


if __name__ == "__main__":
    main()
