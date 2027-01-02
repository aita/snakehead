# SPDX-License-Identifier: MIT
# snakehead: mode=python
class Vector:
    def __init__(self):
        self.items = [None] * 4
        self.count = 0

    def push(self, x):
        self.items[self.count] = x
        self.count += 1

    def each(self, f):
        i = 0
        while i < self.count:
            f(self.items[i])
            i += 1


def first(v, f):
    return f(v)
