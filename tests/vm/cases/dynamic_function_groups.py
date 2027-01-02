# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Functions of several shapes kept in one field: of other arities and results, closures, a bound method, built-ins, a class."""


class T:
    def __init__(self, fn):
        self.fn = fn

    def run(self, x):
        return self.fn(x)


class M:
    def __init__(self, k):
        self.k = k

    def me(self, x):
        return self.k + x


def one(x):
    return x


def two(x):
    return None


def three(x):
    return str(x)


def four(x, y):
    return x


def mk(n):
    def inner(x):
        return x * n

    return inner


for f in [one, two, three, four, mk(3), M(4).me, len, str, lambda x: [x], M]:
    try:
        r = T(f).run(5)
        print(type(r).__name__, r if not isinstance(r, M) else r.k)
    except Exception as e:
        print(type(e).__name__, e)
t = T(one)
print(t.run(1))
t.fn = two
print(t.run(1))
t.fn = lambda x: x + 0.5
print(t.run(1))
print(T(one).run("s"), T(one).run(None))
