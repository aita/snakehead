# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""array.array: its items are ints or floats as its typecode says, wherever it is held and whatever is done to it."""
import array as arrays
from array import array
from array import array as numbers


class Row(object):
    KIND = "d"
    WIDE = 4
    HALF = WIDE // 2
    PART = 1.0 / float(WIDE)

    def __init__(self, n):
        self.items = array("d", [0]) * n
        self.fill(n)

    def fill(self, n):
        self.marks = array("i", range(n))
        self.kind = array(self.KIND, [1])

    def total(self):
        t = 0.0
        for x in self.items:
            t += x
        for i in range(len(self.marks)):
            t += self.marks[i] * self.PART + self.HALF
        return t


def grow(a, x):
    a.append(x)
    a.extend([x, x])
    a.insert(0, x)
    last = a.pop()
    a.reverse()
    return a, last, a.index(x), a.count(x), a.tolist(), a[1:], a + a, a * 2, 2 * a


def through(xs):
    out = []
    for x in xs:
        out.append(x)
    first, *rest = xs
    return out, sorted(xs), max(xs), sum(xs), list(xs), first, rest, [x for x in xs], dict(zip(xs, xs)), xs[0], xs[-1:]


def mixed(k):
    a = array("d", [1, 2])
    b = array("i", [1, 2])
    c = a if k else b
    d = [a, b][k]
    c[0] = 5
    c *= 2
    return c, d, c[0], d[0], c == d


def later(code):
    return array(code, [1, 2])[0]


def shadowed():
    array = lambda code, xs: ["not", "one"]
    return array("d", [1])[0]


row = Row(3)
row.items[1] = 2
row.items[0] += 1
print(row.total(), row.kind[0], grow(array("d"), 1), grow(numbers("B"), 1), grow(arrays.array("f"), 2.5))
print(through(array("d", [3, 1, 2])), through(array("H", [3, 1, 2])), mixed(True), mixed(False))
print(later("d"), later("i"), shadowed(), arrays.array("q", b"\1" * 8)[0], array("d", [1]).tobytes(), array("i").typecode)
