# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A function read twice is one object."""


def h(x):
    return x + 1


def k(x):
    return x


def gen(n):
    for i in range(n):
        yield i


def make():
    return lambda: 0


def main():
    x = h
    y = h
    print(x is y, x == y, x is k, x != k, y in {x: 1}, len({x, y, h, k}), x is h, id(x) == id(y))
    print(gen is gen, gen in [h, gen], list(gen(2)), hash(h) == hash(x))

    def inner():
        return 1

    a = inner
    b = inner
    print(a is b, a == b, a in [b], {a: 1}[b])
    fs = [make() for _ in range(3)]
    print(fs[0] is fs[1], len(set(fs)), fs[1] is fs[1])
    table = {"h": h, "k": k}
    print(table["h"] is h, table["k"](5), table["h"](5))
    first = [h] * 2000
    junk = [[i] for i in range(20000)]
    print(len(junk), all(f is h for f in first), first[7](1))


main()
