# SPDX-License-Identifier: MIT
"""Attributes that a method other than __init__ gives a value first as one of several targets, or as a loop's: Python has no place for
a hint there, so none is written."""


class Box:
    def __init__(self):
        self.w = 1

    def place(self, x, y):
        self.x, self.y = x, str(y)
        self.lo, *self.rest = [1, 2, 3]
        self.last, self.seen = None, []

    def walk(self, xs):
        for self.i, name in enumerate(xs):
            self.last = name
            self.seen.append(name)
        return self.i


b = Box()
b.place(1, 2.5)
print(b.x, b.y, b.lo, b.rest, b.last)
print(b.walk(["a", "b"]), b.i, b.last, b.seen)
