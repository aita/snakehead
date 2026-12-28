# SPDX-License-Identifier: MIT
# Functions that call nothing but one another count no depth of the recursion they are called in, and raise as others do.
import sys
import traceback
from array import array


class Table:
    def __init__(self, w: int, h: int) -> None:
        self.w = w
        self.h = h
        self.data = array("d", [0.0]) * (w * h)

    def index(self, x: int, y: int) -> int:
        if 0 <= x < self.w and 0 <= y < self.h:
            return y * self.w + x
        raise IndexError("outside")

    def get(self, xy: tuple[int, int]) -> float:
        x, y = xy
        return self.data[self.index(x, y)]

    def put(self, x: int, y: int, v: float) -> None:
        self.data[self.index(x, y)] = v

    def add(self, x: int, y: int, v: float) -> float:
        self.put(x, y, self.get((x, y)) + v)
        return self.get((x, y))


def even(n: int) -> bool:
    return True if n == 0 else odd(n - 1)


def odd(n: int) -> bool:
    return False if n == 0 else even(n - 1)


def one(n: int) -> int:
    return n + 1


def two(n: int) -> int:
    return one(one(n))


def four(n: int) -> int:
    return two(two(n))


def down(n: int, t: Table) -> float:
    if n == 0:
        return t.add(1, 1, 0.5)
    return down(n - 1, t) + four(n) - n


t = Table(3, 2)
t.put(2, 1, 4.0)
print(t.add(2, 1, 1.5), t.get((0, 0)), four(3), down(100, t), even(10), odd(7))
try:
    t.add(3, 0, 1.0)
except IndexError as e:
    print(e, [f.name for f in traceback.extract_tb(e.__traceback__)])
try:
    even(1000000)
except RecursionError:
    print("RecursionError")
try:
    odd(1000000)
except RecursionError:
    print("RecursionError")
try:
    down(1000000, t)
except RecursionError:
    print("RecursionError")
print(sys.getrecursionlimit() > 0, down(5, t))
for a in (array("f", [1.5, 2.25, -3.0]), array("d", [1.5, 2.25, -3.0])):
    a[-1] = 0.1
    print(a[0], a[-2], a[2], [x for x in a])
for whole in (array("b", [-1, 5]), array("B", [255, 5]), array("h", [-300, 5]), array("H", [65535, 5]), array("i", [-70000, 5]),
              array("I", [4294967295, 5]), array("l", [-1 << 31, 5]), array("L", [4294967295, 5]), array("q", [-1 << 63, 5]),
              array("Q", [(1 << 64) - 1, 5])):
    whole[1] = 77
    print(whole.typecode, whole[0], whole[-1], sum(whole))
    try:
        whole[2]
    except IndexError as e:
        print(e)
