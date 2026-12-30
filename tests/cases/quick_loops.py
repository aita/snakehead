# SPDX-License-Identifier: MIT
# The quick copy of a range() loop over an array of floats (docs/design/quick-loops.md): where it stops, the loop goes on
# from that round, with its own values, exceptions and tracebacks.
import sys
import traceback
from array import array
from collections.abc import Callable


class Grid:
    def __init__(self, w: int, h: int) -> None:
        self.width = w
        self.height = h
        self.data = array("d", [0.0]) * (w * h)

    def _idx(self, x: int, y: int) -> int:
        if 0 <= x < self.width and 0 <= y < self.height:
            return y * self.width + x
        raise IndexError

    def __getitem__(self, x_y: tuple[int, int]) -> float:
        (x, y) = x_y
        return self.data[self._idx(x, y)]

    def __setitem__(self, x_y: tuple[int, int], val: float) -> None:
        (x, y) = x_y
        self.data[self._idx(x, y)] = val


class Loud(Grid):
    def __setitem__(self, x_y: tuple[int, int], val: float) -> None:
        if x_y == (2, 1):
            print("two, one", val)
        (x, y) = x_y
        self.data[self._idx(x, y)] = val


class Late(Grid):
    def __init__(self, w: int, h: int) -> None:
        self.width = w
        self.data = array("d", [1.5]) * (w * h)


class Checked:
    """A store that asks more of its arguments."""

    def __init__(self, n: int) -> None:
        self.n = n
        self.scale = 0.5
        self.items = array("d", [1.0]) * n

    def put(self, i: int, v: float) -> None:
        if i < 0 or i == self.n - 2:
            raise ValueError("not there")
        w = v * self.scale
        if not i != 3:
            raise KeyError(i)
        self.items[i] = -w + v * v


def fill(g: Grid) -> Grid:
    for i in range(len(g.data)):
        g.data[i] = float(i * i % 7) - 2.5
    return g


def relax(omega: float, g: Grid, x0: int, x1: int, y0: int, y1: int) -> None:
    for y in range(y0, y1):
        for x in range(x0, x1):
            g[x, y] = omega * 0.25 * (g[x, y - 1] + g[x, y + 1] + g[x - 1, y] + g[x + 1, y]) + (1.0 - omega) * g[x, y]


def shown(xs: array[float]) -> list[float]:
    return [round(v, 6) for v in xs]


def raised(f: Callable[[], None]) -> None:
    try:
        f()
    except Exception as e:
        print(type(e).__name__, e, [(t.name, t.lineno) for t in traceback.extract_tb(e.__traceback__)][2:])


def relaxed(omega: float, g: Grid, x0: int, x1: int, y0: int, y1: int) -> None:
    raised(lambda: relax(omega, g, x0, x1, y0, y1))
    print(shown(g.data))


relaxed(1.25, fill(Grid(6, 5)), 1, 5, 1, 4)
# an index past the end in the middle of a row, below zero, and a row that is not there
for a, b, c, d in ((1, 9, 1, 4), (-2, 4, 1, 4), (0, 3, 1, 2), (1, 5, 1, 9), (1, 5, 0, 3), (1, 5, -3, 3), (5, 1, 1, 4)):
    relaxed(1.25, fill(Grid(6, 5)), a, b, c, d)

# bounds and rows past 64 bits
big = 2 ** 70
for a, b, c, d in ((1, big, 1, 4), (big, big + 2, 1, 4), (-big, 3, 1, 4), (1, 5, big, big + 1), (2 ** 62 - 1, 2 ** 62 + 1, 1, 2)):
    relaxed(0.5, fill(Grid(6, 5)), a, b, c, d)

# sizes whose product passes 64 bits, or that are no small ints
g = fill(Grid(6, 5))
g.width = 2 ** 40
g.height = 2 ** 40
relaxed(0.5, g, 1, 5, 2 ** 39, 2 ** 39 + 1)
g.width = big
relaxed(0.5, g, 1, 5, 1, 2)
g.width = 6
g.height = big
relaxed(0.5, g, 1, 5, 1, 4)

# another class's method, a field not set, items that are no numbers
relaxed(1.25, fill(Loud(6, 5)), 1, 5, 1, 4)
relaxed(1.25, Late(6, 5), 1, 5, 1, 4)
g = Grid(4, 4)
g.data = array("d", [float("inf"), 1.0, -0.0, float("nan")] * 4)
relax(1.0, g, 1, 3, 1, 3)
print([str(v) for v in g.data])


def along(xs: array[float], ys: array[float], k: float, n: int) -> None:
    for i in range(n):
        ys[i] = xs[i] * k + ys[i]


def carried(xs: array[float], k: float, a: int, b: int) -> None:
    for i in range(a, b):
        xs[i] = xs[i - 1] * k + xs[i]


def beside(xs: array[float], ys: array[float], b: int) -> None:
    for i in range(1, b):
        xs[i] = ys[i - 1] + xs[i - 1]


def onto_one(xs: array[float], ys: array[float], j: int, b: int) -> None:
    for i in range(b):
        xs[j] = xs[j] + ys[i]


def put_two(c: Checked, a: int, b: int) -> None:
    for i in range(a, b):
        c.put(i, c.items[i] * 3.0)


def put_all(a: int, b: int) -> None:
    kept = Checked(8)
    raised(lambda: put_two(kept, a, b))
    print(list(kept.items))


# arrays themselves, the same one twice, an index from the end, one too short, C floats
xs = array("d", [1.0, 2.0, 3.0, 4.0])
ys = array("d", [0.5, 0.25, 0.125, 0.0])
along(xs, ys, 2.0, 4)
print(list(xs), list(ys))
along(xs, xs, 0.5, 4)
print(list(xs))
raised(lambda: along(xs, array("d", [1.0, 1.0]), 2.0, 4))
carried(xs, 0.5, 0, 4)
print(list(xs))
raised(lambda: carried(xs, 0.5, -3, 6))
print(list(xs))
beside(xs, ys, 4)
beside(xs, xs, 4)
print(list(xs))
onto_one(xs, ys, 1, 4)
onto_one(xs, xs, 2, 4)
onto_one(xs, xs, -1, 4)
print(list(xs))
raised(lambda: onto_one(xs, ys, 4, 4))
small = array("f", [0.1, 0.2, 0.3, 0.4])
carried(small, 0.1, 1, 4)
along(xs, small, 0.1, 4)
along(small, ys, 0.1, 4)
print(list(small), list(ys))
for a, b in ((0, 3), (4, 8), (4, 7), (-1, 2)):
    put_all(a, b)

# more rounds than a block between two safe points has
long = array("d", [1.0]) * 9000
carried(long, 0.999, 1, len(long))
print(long[1], long[4095], long[4096], long[4097], long[8999])


# where no more calls may begin, the store's is the one that raises
def deep(n: int, g: Grid) -> int:
    if n > 0:
        return deep(n - 1, g)
    relax(1.0, g, 1, 5, 1, 4)
    return 0


def deepest() -> bool:
    n = 0
    while True:
        try:
            deep(n, fill(Grid(6, 5)))
        except RecursionError:
            return n > 50
        n += 1


sys.setrecursionlimit(200)
print(deepest())
