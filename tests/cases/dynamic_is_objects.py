# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""`is` and `is not` of two values of no known type: an object of a class is itself alone, whatever the other
is, and a function, None, a bool and the lists of the program are as CPython has them."""


class Box:
    def __init__(self, v):
        self.v = v


class Lid(Box):
    pass


def same(a, b):
    return a is b


def other(a, b):
    return a is not b


def f():
    return 1


def g():
    return 2


def find(items, wanted):
    for i in range(len(items)):
        if items[i] is wanted:
            return i
    return -1


def main():
    x = Box(1)
    y = Box(1)
    z = Lid(1)
    xs = [1]
    things = [x, y, z, None, True, False, "a", xs, [1], f, g, Box, Lid]
    for a in things:
        row = ""
        for b in things:
            row += "1" if same(a, b) else "0"
            assert same(a, b) != other(a, b)
        print(row)
    print(same(x, x), same(x, y), other(x, y), same(None, None), same(f, f), same(f, g), same(x, None), same(None, x))
    print(find(things, y), find(things, xs), find(things, Lid), find(things, Box(1)))
    w = x
    w.v = 7
    print(same(w, x), x.v)


main()
