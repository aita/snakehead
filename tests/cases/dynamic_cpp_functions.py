# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Function values and generators of dynamic code through the C++ path (docs/design/
# microcontroller.md 9.8, stage 4): module functions, lambdas and nested defs as values, called
# by position and keyword with defaults and CPython's TypeErrors; key= functions; generators
# walked a step at a time by for, next, zip and enumerate.
from collections.abc import Iterator


def power(base, exp=2, *, scale=1):
    return scale * base**exp


def compose(f, g):
    def both(x):
        return f(g(x))

    return both


def counter(start):
    n = start
    while True:
        yield n
        n += 1


def evens(limit: int) -> Iterator[int]:
    i = 0
    while i < limit:
        yield i
        i += 2


def apply_all(fs, v):
    out = []
    for f in fs:
        out.append(f(v))
    return out


def values():
    p = power
    print(p(3), p(3, 3), p(2, exp=5), p(base=4), p(2, scale=10), p(2, 3, scale=2))
    inc = lambda v, by=1: v + by
    twice = compose(inc, inc)
    print(inc(1), inc(1, by=5), twice(10), compose(p, inc)(2))
    table = {"sq": p, "inc": inc, "neg": lambda v: -v}
    for name in sorted(table):
        print(name, table[name](7))
    print(apply_all([p, inc, twice, len], [1, 2, 3]) if False else apply_all([p, inc, twice], 3))
    for call in (lambda: p(), lambda: p(1, 2, 3), lambda: p(1, sides=2), lambda: p(2, base=1), lambda: inc()):
        try:
            print(call())
        except TypeError as e:
            print("TE", e)


def keys():
    words = ["pear", "fig", "banana", "kiwi"]
    print(sorted(words, key=len), sorted(words, key=lambda w: w[-1], reverse=True))
    print(min(words, key=len), max(words, key=lambda w: (len(w), w)))
    nums = [5, -3, 2, -8]
    nums.sort(key=abs)
    print(nums)
    nums.sort(key=lambda v: -v, reverse=True)
    print(nums)


def generators():
    c = counter(10)
    print(next(c), next(c))
    for i, v in enumerate(c):
        if i == 2:
            break
        print("enum", i, v)
    print(list(zip("abc", counter(0))), list(evens(7)), sum(evens(10)))
    g = evens(5)
    a, b, c3 = g
    print(a, b, c3)
    try:
        x, y = evens(8)
    except ValueError as e:
        print("VE", e)
    it = evens(4)
    print(next(it), next(it), next(it, "end"))
    ev = evens(9)
    print(2 in ev, 3 in ev, next(ev, "none"))
    seen = []
    for v in counter(1):
        if v > 3:
            break
        seen.append(v)
    print(seen)


if __name__ == "__main__":
    values()
    keys()
    generators()
