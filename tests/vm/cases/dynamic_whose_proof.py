# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What a read of an attribute that one class has proves of the object: in a try, a loop, a condition, before the name is bound again, and of a name that another class is given."""


class Base:
    pass


class P(Base):
    def __init__(self):
        self.only = 5
        self.also = "a"
        self.gift = 0


class PP(P):
    def __init__(self):
        super().__init__()
        self.deep = 1


class Q(Base):
    def __init__(self):
        self.also = "q"
        self.other = [1]


class H:
    def __init__(self, o):
        self.o = o


def a(d):
    try:
        x = d.only
        d.also = "set"
    except AttributeError as e:
        d.also = "handler"
        return str(e), d.also
    return x, d.also


def b(d, n):
    for i in range(n):
        d.only += 1
        d.also = "loop"
    d.also = "after"
    return d.also


def c(d, flag):
    if flag and d.only:
        d.also = "both"
    d.also += "!"
    y = flag or d.only
    d.also += "?"
    return y, d.also


def d_(d, other):
    d.only = d.only + 1
    d = other
    d.also = "rebound"
    return d.also


def e(d):
    if d.only == 5:
        d.only = 6
    else:
        d.only -= 1
    d.only //= 2
    return d.only, d.also, [d.only for _ in range(2)], (lambda: d.only)()


def f(d):
    return [d.only if hasattr(d, "only") else d.also, getattr(d, "only", None)]


def g(d):
    while d.only > 0:
        d.only -= 2
        d.also = "w"
    d.also += "z"
    return d.also, d.only


def h(d):
    d.gift = 9
    k = d.gift
    d.also = "g"
    return k, d.also


def i(d):
    v = d.deep
    d.only = v
    return d.only, type(d).__name__


def tries(fn, *args):
    try:
        return fn(*args)
    except AttributeError as x:
        return str(x)


for mk in (P, Q, PP, Base):
    for k in range(3):
        hold = H(mk())
        print(mk.__name__, k, tries(a, hold.o), tries(b, hold.o, k), tries(c, hold.o, k % 2 == 1), tries(d_, hold.o, H(Q()).o))
        hold = H(mk())
        print(tries(e, hold.o), tries(f, hold.o), tries(g, hold.o), tries(h, hold.o), tries(i, hold.o), sorted(["x", tries(lambda: hold.o.also)]))
