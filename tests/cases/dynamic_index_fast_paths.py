# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What dynamic code reads and stores by an index, and asks of a tuple, by its shortest ways: a class's own
# __getitem__ that takes an int or a tuple, arrays of each kind, and what each gives beside its common case.
from array import array
from collections import namedtuple
from typing import NamedTuple


class Rows:
    def __init__(self, w, h):
        self.data = [array("d", [0]) * w for y in range(h)]

    def __getitem__(self, at):
        if isinstance(at, tuple):
            return self.data[at[1]][at[0]]
        return self.data[at]

    def __setitem__(self, at, v):
        if isinstance(at, tuple):
            self.data[at[1]][at[0]] = v
        else:
            self.data[at] = v


class Below(Rows):
    pass


class Two:
    def __getitem__(self, at, more=5):
        return (at, more)


class Raises:
    def __getitem__(self, at):
        raise KeyError(at)


class Bare:
    pass


class Pair(NamedTuple):
    a: int
    b: int

    def total(self):
        return self.a + self[1]


class Sized:
    def __abs__(self):
        return "abs"


Point = namedtuple("Point", "x y")


def attempt(f, *args):
    try:
        r = f(*args)
        print(type(r).__name__, r)
    except Exception as e:
        print(type(e).__name__, e)


def item(a, k):
    return a[k]


def put(a, k, v):
    a[k] = v
    return a[k]


def is_tuple(x):
    return isinstance(x, tuple)


for rows in (Rows(3, 2), Below(3, 2)):
    rows[1, 0] = 2.5
    rows[1][2] = 7
    rows[0][-1] = -1.5
    rows[0], rows[1] = rows[1], rows[0]
    for k in (0, 1, -1, (1, 1), (2, 0), 2, (3, 0), "a", None, 1.0, True, (1,)):
        attempt(item, rows, k)

for box in (Two(), Raises(), Bare(), Pair(3, 4), Point(1, 2)):
    for k in (0, 1, -1, 7, (0, 1)):
        attempt(item, box, k)
print(Pair(3, 4).total())

for code in "dfbBhHiIqQ":
    a = array(code, [1, 2, 3])
    for k in (0, 2, -1, -3, 3, -4, True, 2**70, 1.5, "x"):
        attempt(item, a, k)
        attempt(put, a, k, 1.5)
        attempt(put, a, k, 5)
    attempt(put, a, 1, "s")
    attempt(put, a, 0, 300)
    attempt(put, a, 0, True)
    attempt(put, a, 0, float("nan"))
    print(a)

for x in (1, 1.5, "s", None, True, (), (1, 2), [1], {1: 2}, {1}, Pair(1, 2), Point(1, 2), Bare(), Rows(1, 1), tuple, int, is_tuple, 2**80, b"x", array("d")):
    print(is_tuple(x), end=" ")
print()
for x in (-1, 0, True, -0.0, -2.5, float("-inf"), -(2**80), Sized(), "s", None, [1], Bare()):
    attempt(abs, x)


def absolute(x):
    return abs(x)


for x in (-1, 0, True, -0.0, -2.5, float("-inf"), -(2**80), Sized(), "s", None, [1], Bare()):
    attempt(absolute, x)
