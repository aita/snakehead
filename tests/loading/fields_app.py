# snakehead: mode=python
"""Lists of fields whose hints a module that is loaded may not keep: each is made as a typed one, and is a list of any values again after a few reads
that go the long way, or for a value of another type (tests/loading_test.py)."""
import importlib
import json
import sys

import shares_api

sys.path.insert(0, sys.argv[1])


class Ops:
    def __init__(self):
        self.ints: list[int] = [1, 2, 3]
        self.floats: list[float] = [0.5, 1.5]
        self.strs: list[str] = ["a", "b"]

    def get(self, name, i):
        return getattr(self, name)[i]

    # (loops that are written for lists of such items, so that the lists are made as such)
    def ints_sum(self):
        t = 0
        for x in self.ints:
            t += x
        return t

    def floats_sum(self):
        t = 0.0
        for x in self.floats:
            t += x
        return t

    def count(self, c):
        n = 0
        for x in self.strs:
            if x == c:
                n += 1
        return n


def past(f):
    try:
        print(f())
    except IndexError as e:
        print("IndexError", e)


def main():
    print(importlib.import_module("shares").last(), shares_api.store.xs)
    for name, values in [("ints", [7, 2 ** 70, "x"]), ("floats", [2.5, float("nan"), 1]), ("strs", ["q", "é", None])]:
        for n in range(6):
            o = [Ops(), json.loads("1")][0]
            xs = getattr(o, name)
            print(o.ints_sum(), o.floats_sum(), o.count("a"))
            for _ in range(n):
                past(lambda: o.get(name, len(xs)))
                past(lambda: xs[-1])
                past(lambda: xs[True])
            for i, v in enumerate(values):
                xs[i % 2] = v
                print(xs[0], xs[1], o.get(name, 0), getattr(o, name) is xs, len(xs))
                xs.append(v)
                print(xs, [x for x in xs], xs.pop(), xs.index(xs[1]) if n else None, xs == getattr(o, name))
            del xs[0]
            xs.insert(0, values[2])
            print(xs, xs[0], values[2] in xs, xs[1:], xs + [1])


main()
