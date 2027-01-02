# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Copies of a function for the types that its calls pass (docs/design/dynamic-speed.md, 2): of one that assigns its
parameter, whose isinstance() is then asked when it runs, and of one whose name is a str of the program that nothing looks up."""


def collatz(a, n):
    steps = 0
    while a < n:
        b = a
        while b > 1:
            if b % 2 == 0:
                b = b // 2
            else:
                b = b * 3 + 1
            steps = steps + 1
        a = a + 1
    return steps, a


def becomes(x, n):
    # an int that is a float from the second round on
    kinds = []
    for _ in range(n):
        kinds.append("int" if isinstance(x, int) else "float" if isinstance(x, float) else "other")
        x = x / 2
    return kinds, x


def texts(x):
    if isinstance(x, int):
        x = str(x) + "!"
    if isinstance(x, str):
        return x * 2
    return x


def passes(x, n):
    # what it passes on is not what it was given
    x = x * 0.5 if n else x
    return texts(x)


def halves(x, k):
    x += k
    x //= 2
    return x


def mandel(w, h, top):
    count = 0
    y = 0
    while y < h:
        x = 0
        while x < w:
            if x * 3.0 / w - top < y * 2.0 / h - 1:
                count = count + 1
            x = x + 1
        y = y + 1
    return count


class Box:
    def __init__(self, v):
        self.v = v

    def scaled(self, k):
        k = k + 1
        return self.v * k


def told(name, x):
    print(name, x)


def main():
    told("collatz", collatz(1, 30))
    told("collatz", collatz(1.0, 6))
    told("becomes", becomes(7, 3))
    told("becomes", becomes(1.5, 2))
    told("texts", [texts(3), texts("ab"), texts(2.5)])
    told("passes", [passes(3, 0), passes(3, 1), passes(2.5, 0)])
    told("halves", [halves(7, 2), halves(7.5, 2), halves(7, 0.5), halves(True, 1)])
    told("mandel", [mandel(8, 6, 2.0), mandel(4, 4.0, 2)])
    b = Box(3)
    told("scaled", [b.scaled(2), b.scaled(0.5)])
    try:
        told("mixed", collatz("a", 3))
    except TypeError as e:
        print(type(e).__name__, e)


main()
