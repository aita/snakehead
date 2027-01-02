# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Methods that no call comes to though the program says their names (Semantic.Apart.idle_defs), and a table's functions called with
what `f, *args = entry` leaves: the loops over the arrays keep their types."""
from array import array


class Flat:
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
        """Fills it: no call in this program gives any data."""
        for y in range(self.height):
            for x in range(self.width):
                self[x, y] = data[y][x]
        return self

    def indexes(self):
        for y in range(self.height):
            for x in range(self.width):
                yield x, y

    def copy_data_from(self, other):
        self.data[:] = other.data[:]


class Rows(Flat):
    def __init__(self, w, h, data=None):
        self.width = w
        self.height = h
        self.data = [array("d", [0]) * w for y in range(h)]
        if data is not None:
            self.setup(data)

    def __getitem__(self, idx):
        if isinstance(idx, tuple):
            return self.data[idx[1]][idx[0]]
        else:
            return self.data[idx]

    def __setitem__(self, idx, val):
        if isinstance(idx, tuple):
            self.data[idx[1]][idx[0]] = val
        else:
            self.data[idx] = val

    def copy_data_from(self, other):
        for l1, l2 in zip(self.data, other.data):
            l1[:] = l2


def relax(omega, G, cycles):
    for p in range(cycles):
        for y in range(1, G.height - 1):
            for x in range(1, G.width - 1):
                G[x, y] = omega * 0.25 * (G[x, y - 1] + G[x, y + 1] + G[x - 1, y] + G[x + 1, y]) + (1.0 - omega) * G[x, y]


def grid(loops, n, cycles, Array):
    total = 0.0
    for _ in range(loops):
        G = Array(n, n)
        G[1, 1] = 1.5
        relax(1.25, G, cycles)
        total += G[2, 2]
    return total


def factor(A):
    n = min(A.height, A.width)
    for j in range(n):
        if A[j][j] == 0:
            raise ValueError("zero pivot")
        recp = 1.0 / A[j][j]
        for k in range(j + 1, n):
            A[k][j] *= recp
        for i in range(j + 1, n):
            for m in range(j + 1, n):
                A[i][m] -= A[i][j] * A[j][m]


def rows(loops, n):
    A = Rows(n, n)
    for x, y in A.indexes():
        A[x, y] = 1.0 / (1 + x + y) + (2.0 if x == y else 0.0)
    lu = Rows(n, n)
    for _ in range(loops):
        lu.copy_data_from(A)
        factor(lu)
    lu[0], lu[1] = lu[1], lu[0]
    return lu[n - 1, n - 1] + lu[0][1]


def words(loops, text):
    return text * loops


TABLE = {"grid": (grid, 9, 3, Flat), "rows": (rows, 8), "words": (words, "ab")}


def once(name, func, *args):
    return name, func(2, *args)


def named(name):
    func, *args = TABLE[name]
    return func(3, *args)


class Late:
    """An attribute that one method alone gives, which nothing calls."""

    def __init__(self):
        self.a = 1

    def fill(self, x):
        self.b = x
        self.a = x


class Maker:
    def __init__(self, x=None):
        self.x = None
        if x is None:
            self.x = "none given"
        else:
            self.fill(x)

    def fill(self, x):
        self.x = [x] * 2


def by_text(o, n):
    return getattr(o, "fill")(n)


print(grid(1, 9, 3, Flat))
print(rows(2, 8))
for key in ("grid", "rows", "words"):
    print(once(key, *TABLE[key]), named(key))
late = Late()
try:
    print(late.a, late.b)
except AttributeError as e:
    print("AttributeError:", e)
print(Maker().x, Maker(3).x)
m = Maker()
by_text(m, 4)
print(m.x)

if __name__ == "__main__":
    func, *args = TABLE["grid"]
    n = 1
    while n < 3:
        print(func(n, *args))
        n += 1
