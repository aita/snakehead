# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Functions given as class attributes: an object has them as methods, whatever parameters they take; a built-in or a class it has not."""


def other(self, q):
    return "other", self.k, q


class T:
    take = other
    give = lambda self, q: ("lam", self.k, q)

    def __init__(self):
        self.k = 3

    def run(self):
        return self.take(1), self.give(2)

    def m(self, q):
        return "m", self.k, q

    size = len
    kind = dict


class U(T):
    def take(self, q):
        return "U.take", q

    give = 7


def go(o):
    return o.take(5), o.size([1, 2]), o.kind(a=1)


t = T()
print(t.run(), t.take(5), t.give(6), t.size([1]), t.kind(b=2))
print(go(t), go(U()), t.give(6))
f = t.take
print(f(9), T.take(t, 10), T.give(t, 3), f.__name__, t.give.__name__, t.take == t.take, t.take is t.take, len({t.take, t.take}))
u = U()
print(u.take(1), u.give)
try:
    u.run()
except TypeError as e:
    print(e)


def many(*xs, **k):
    return len(xs), sorted(k)


def none():
    return 1


def named(self, x=4, *, y=5):
    return x, y


def adder(n):
    def add(self, x):
        return n + x + self.k

    return add


def outer(f):
    def wrapper(*a, **k):
        return "wrapped", f(*a, **k)

    return wrapper


class Loose:
    a = many
    b = none
    c = named
    d = adder(10)
    e = outer(named)
    g = adder

    def __init__(self):
        self.k = 100

    def all(self, *xs):
        return self.a(*xs), self.c(*xs), self.d(1), self.e(*xs, y=8)


def loose(o):
    f = o.a
    print(o.a(1, 2), f(1), f(), o.a(z=1), o.c(), o.c(1, y=2), o.c(x=3))
    d = o.d
    print(d(1), o.d(2), o.d(x=3), d == o.d, d == o.c, o.e(6), o.all(9))
    e = o.e
    print(e(y=1), str(d)[:26], str(o.b)[:27], callable(o.b), type(o.c).__name__)
    for g in [lambda: o.b(), o.b, lambda: o.c(1, 2), lambda: o.c(1, 2, 3), lambda: o.d(), lambda: o.g(1)]:
        try:
            print(g())
        except TypeError as x:
            print(x)
    print(sorted([3, 1, 2], key=o.c), list(map(o.a, [1, 2])), sorted([3, 1, 2], key=o.a), max([1, 5, 2], key=d))


loose(Loose())
z = Loose()
print(z.all(9), z.d(1), z.a(1), Loose.c(z, 3), Loose.a())
