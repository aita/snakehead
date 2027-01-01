# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The same of the other special methods, a built-in and a class among their values."""


def enter(self):
    print("enter", self.n)
    return self


def leave(self, kind, value, tb):
    print("leave", kind is None)
    return True


def both(self, o):
    return NotImplemented if isinstance(o, str) else ("both", self.n)


class C:
    __enter__ = enter
    __exit__ = leave
    __iter__ = lambda self: iter([self.n, self.n + 1])
    __contains__ = lambda self, x: x == self.n
    __bool__ = lambda self: self.n > 1
    __neg__ = lambda self: -self.n
    __int__ = lambda self: self.n
    __float__ = lambda self: self.n + 0.5
    __index__ = lambda self: self.n
    __add__ = both
    __radd__ = both
    __iadd__ = lambda self, o: "iadd"
    __getitem__ = [10, 20, 30].__getitem__
    __call__ = dict
    __format__ = lambda self, spec: "F" + spec
    __setitem__ = lambda self, k, v: print("set", k, v)
    __version__ = "1.0"
    __slots_like__ = 4

    def __init__(self, n):
        self.n = n


class D(C):
    __neg__ = lambda self: "D neg"

    def __bool__(self):
        return False


def use(o):
    with o as x:
        print(list(x), o.n in o, 7 in o, bool(o), -o, int(o), float(o), [1, 2, 3, 4][o])
        raise ValueError(1)
    print(o + 1, 1 + o, o[1], o(a=2), f"{o:abc}", o.__version__, o.__slots_like__)
    o[1] = 2
    try:
        o + "x"
    except TypeError as e:
        print(e)
    print(o.__neg__(), o.__int__(), o.__add__(3), (o.__add__("s")))
    o += 1
    print(o)


use(C(1))
use(D(2))
c = C(3)
print(-c, c + 1, 2 + c, c[2], list(c), 3 in c, c(b=1), bool(c), -D(1), bool(D(5)))
