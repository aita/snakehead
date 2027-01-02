# SPDX-License-Identifier: MIT
# snakehead: mode=python
# index() and find() with bounds, __index__, the __getitem__ protocol, reversed(), dict views as sets,
# dict | and |=, ranges' attributes: found by running CPython's own tests (tests/cpython_survey.py)
import math


def t(name, f):
    try:
        print(name, repr(f()))
    except Exception as e:
        print(name, type(e).__name__, e)


class I:

    def __init__(self, v):
        self.v = v

    def __index__(self):
        return self.v


class Seq:

    def __init__(self, n):
        self.n = n

    def __getitem__(self, i):
        if i < self.n:
            return i
        raise IndexError

    def __len__(self):
        return self.n


class CI:

    def __init__(self):
        self.i = 0

    def __call__(self):
        self.i += 1
        return self.i


def a(x):
    return x


big = 2**100

L = [1, 2, 3, 4, 2]

T = (1, 2, 3, 4, 2)

S = "a b  c a"

D = {1: 2, 3: 4}

def ior():
    d = {1: 2}
    d |= [(3, 4)]
    return d


R = range(10, 30, 5)

t("tuple.index2", lambda: T.index(2, 2))
t("tuple.index3", lambda: T.index(2, 2, 9))
t("tuple.index4", lambda: T.index(1, -1))
t("list.index2", lambda: L.index(2, 2))
t("list.index3", lambda: L.index(2, -3, big))
t("find big", lambda: S.find("a", 1, big))
t("find none", lambda: S.find("a", 1, None))
t("find none2", lambda: S.find("a", None, None))
t("rfind none", lambda: S.rfind("a", None, -1))
t("index none", lambda: S.index("a", None, None))
t("count none", lambda: S.count("a", None, None))
t("startswith none", lambda: S.startswith("a", None, None))
t("find 4", lambda: S.find("a", 1, 2, 3))
t("split none1", lambda: S.split(None, 1))
t("rsplit none1", lambda: S.rsplit(None, 1))
t("split kw", lambda: S.split(sep=None, maxsplit=1))
t("slice big", lambda: L[0:big])
t("slice big2", lambda: L[-big:big])
t("slice bigstep", lambda: L[::big])
t("slice idx", lambda: L[I(1):I(3)])
t("item idx", lambda: L[I(1)])
t("titem idx", lambda: T[I(1)])
t("sitem idx", lambda: S[I(2)])
t("rep idx", lambda: L * I(2))
t("rep idx2", lambda: I(2) * S)
t("range idx", lambda: list(range(I(3))))
t("item big", lambda: L[big])
t("rep big", lambda: L * big)
t("seq iter", lambda: list(a(Seq(3))))
t("seq in", lambda: 2 in a(Seq(3)))
t("seq sum", lambda: sum(a(Seq(4))))
t("seq for", lambda: [x + 1 for x in a(Seq(3))])
t("seq rev", lambda: list(reversed(a(Seq(3)))))
t("iter2", lambda: list(iter(CI(), 5)))
t("rev range", lambda: list(reversed(a(range(3)))))
t("rev dict", lambda: list(reversed(D)))
t("rev keys", lambda: list(reversed(D.keys())))
t("rev items", lambda: list(reversed(D.items())))
t("rev values", lambda: list(reversed(D.values())))
t("keys -", lambda: D.keys() - {1})
t("keys &", lambda: D.keys() & [1])
t("keys |", lambda: D.keys() | {9})
t("keys ^", lambda: D.keys() ^ {1})
t("items &", lambda: D.items() & {(1, 2)})
t("keys <", lambda: D.keys() < {1, 3, 5})
t("keys ==", lambda: D.keys() == {1, 3})
t("keys <=", lambda: D.keys() <= D.keys())
t("keys isdisjoint", lambda: D.keys().isdisjoint([7]))
t("dict |", lambda: D | {5: 6})
t("dict |=", ior)
t("range.start", lambda: (R.start, R.stop, R.step))
t("range.index", lambda: R.index(15))
t("range.count", lambda: R.count(15))
t("range slice", lambda: R[1:3])
