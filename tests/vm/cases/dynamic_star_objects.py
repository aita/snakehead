# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Objects unpacked with a starred target, sets of |, and what a KeyError holds, in dynamic code."""
from __future__ import annotations


class Seq:
    def __init__(self, items):
        self.items = items

    def __getitem__(self, i):
        return self.items[i]

    def __iter__(self):
        return iter(self.items)

    def __contains__(self, x):
        return x in self.items

    def __len__(self):
        return len(self.items)


class Loud(Seq):
    def __getitem__(self, i):
        return ("loud", self.items[i])


class Bad:
    def __init__(self, n):
        self.n = n


class MyErr(Exception):
    def __init__(self, a, b):
        super().__init__(a, b)
        self.a = a


def tries(f, *args):
    try:
        print(f(*args))
    except Exception as e:
        print(type(e).__name__, str(e), repr(e))


def star(v):
    a, *b, c = v
    return (a, b, c)


def star_first(v):
    *a, b = v
    return (a, b)


def two(v):
    a, b = v
    return (a, b)


def gen(n):
    for i in range(n):
        yield i


def main():
    s = Seq([1, 2, 3])
    for v in ([1, 2, 3, 4], (1, 2), "abcd", gen(5), {"a": 1, "b": 2}, s, [1], 5, Bad(1), range(4), Seq([1])):
        tries(star, v)
    for v in ([1, 2, 3, 4], s, "", Seq([5, 6])):
        tries(star_first, v)
        tries(two, v)
    print(s[1], Loud([7, 8])[0], 2 in s, 9 not in s, len(s))
    l = Loud([7, 8])
    for q in (s, l):
        print(q[1], 7 in q, [x for x in q])
    a = {1, 2, 3}
    a |= a
    f = frozenset([1, 2])
    print(a | a, f | a, type(f | f).__name__, a | f, f | {9}, type(f - a).__name__)
    big = {"a%d" % i for i in range(5)}
    print(sorted(big))
    for bad in ({"x": 1}, ):
        try:
            bad["nope'"]
        except KeyError as e:
            print(str(e), repr(e), e.args)
        try:
            bad[(1, "a")]
        except KeyError as e:
            print(str(e), repr(e), e.args)
    try:
        {}.popitem()
    except KeyError as e:
        print(str(e), repr(e), e.args)
    try:
        set().pop()
    except KeyError as e:
        print(str(e), repr(e))
    try:
        raise KeyError("a", 2)
    except KeyError as e:
        print(str(e), repr(e))
    try:
        raise MyErr("p", 3)
    except MyErr as e:
        print(str(e), repr(e), e.args)
    print({1, "a", 2.5, None, (1, 2)} == {None, "a", 1, 2.5, (1, 2)})
    print({3000, 100, 7, 55, 1023, 64}, {"x"}, {1, 2} <= {1, 2, 3})
    d = {**{"a": 1}, "b": [*[1, 2], 3]}
    print(d, max([3, 1, 2], key=lambda x: -x), sorted({"b": 1, "a": 2}.items()))
    x = [1, 2, 3]
    x[0], *x[1:] = [9, 8, 7]
    print(x)
    for a, *b in [(1, 2, 3), (4,), "xyz"]:
        print(a, b)


main()
