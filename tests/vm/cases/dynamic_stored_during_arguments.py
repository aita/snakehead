# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A call whose arguments store another method, by a name made as the program runs: the method is looked up before them."""


class A:
    def __init__(self, tag):
        self.tag = tag

    def run(self, x, y=0):
        return "run", self.tag, x, y

    def two(self, x):
        return "two", x


class B(A):
    def run(self, x, y=0):
        return "B.run", self.tag, x, y


class Called:
    def __init__(self, n):
        self.n = n

    def __call__(self, x):
        return "called", self.n, x

    def run(self, x):
        return "not this one", x


class Plain:
    def run(self, x):
        return "nor this", x


def put(o, n, v, r):
    setattr(o, n + "n", v)
    return r


def shown(f):
    try:
        print(f())
    except (TypeError, AttributeError) as e:
        print(type(e).__name__, e)


def go(o):
    shown(lambda: o.run(put(o, "ru", lambda x: ("own", x), 1)))
    shown(lambda: o.run(len("abc")))
    shown(lambda: o.run(put(o, "ru", Called(7), 2)))
    shown(lambda: o.run(len("abcd")))
    shown(lambda: o.run(put(o, "ru", Plain(), 3)))
    shown(lambda: o.run(len("abcde")))
    shown(lambda: o.run(put(o, "ru", 5, 4)))
    shown(lambda: o.run(len("abcdef")))
    shown(lambda: o.run(put(o, "ru", str, 5)))
    shown(lambda: o.run(len("x")))
    shown(lambda: o.two(put(o, "tw", o.run, 6)))
    shown(lambda: o.none(len("x")))


go(A("a"))
go(B("b"))
for o in [A(1), B(2), Called(3), Plain()]:
    shown(lambda: o.run(len("ab")))
    shown(lambda: o.run(len("ab"), len("c")))
    shown(lambda: o.run(len("ab"), y=len("c")))
    shown(lambda: o.run(len("ab"), len("c"), len("d")))
a = A("typed")
a.two(put(a, "ru", a.two, 1))
shown(lambda: a.run(len("q")))
b = B("c")
shown(lambda: b.run(put(b, "ru", Called(1), 1)))
print(b.run(len("abc")), A("z").run(len("a"), len("b")))
