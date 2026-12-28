# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""A method read off its class: C.m(o), map(C.m, ...), static and class methods of a class that a name holds."""

from functools import partial


class P:
    label = "p"

    def __init__(self, n=0):
        self.n = n

    def add(self, k, *, m=1):
        return ("P", self.n + k * m)

    def each(self, *xs, **kw):
        return (self.n, xs, kw)

    def __len__(self):
        return self.n

    @staticmethod
    def double(a, b=1):
        return a * 2 + b

    @classmethod
    def named(cls, a):
        return (cls.__name__, a)

    @classmethod
    def make(cls, n):
        return cls(n)


class Q(P):
    label = "q"

    def add(self, k, *, m=1):
        return ("Q", P.add(self, k, m=m))


class R(Q):
    def __init__(self, n):
        super().__init__(n + 1)
        self.r = n

    double = 5


def attempt(f, *args, **kw):
    try:
        return f(*args, **kw)
    except TypeError:
        return "TypeError"


print(
    P.add(P(1), 2), P.add(P(1), 2, m=3), P.add(Q(1), 2), Q.add(Q(1), 2), Q.add(R(1), 2)
)
g = P.add
print(g(P(5), 1), list(map(P.add, [P(1), Q(2)], [3, 4])), partial(P.add, P(7))(1))
print(
    P.each(P(1), 2, 3, a=4), P.__len__(P(3)), sorted([P(3), P(1)], key=P.__len__)[0].n
)
print(
    g.__name__,
    Q.add.__qualname__,
    Q.each.__qualname__,
    repr(P.add).startswith("<function P.add at 0x"),
)
print(
    P.double == P.double,
    Q.named == Q.named,
    P.named == Q.named,
    P.add == P.add,
    P.add == Q.add,
    Q.each == P.each,
    len({P.add, P.add, Q.add}),
    callable(P.add),
)
print(
    attempt(P.add),
    attempt(P.add, P(1)),
    attempt(P.add, P(1), 2, 3),
    attempt(P.double),
    attempt(P.named, 1, 2),
)


def through(c):
    d, k = c.named, getattr(c, "make")
    print(
        c.named(1),
        d(2),
        type(k(3)).__name__,
        k(3).n,
        list(map(c.named, "ab")),
        hasattr(c, "add"),
        hasattr(c, "nope"),
        c.label,
    )
    return c.double


print(through(P)(2), through(Q)(2, b=3), through(R))
table = {"add": P.add, "double": P.double, "named": Q.named}
print(table["add"](Q(1), 1), table["double"](4), table["named"](0))
for c in (P, Q, R):
    print(c.add(c(1), 1), c.each(c(2)))
try:
    P.nope
except AttributeError as e:
    print(e)
print(str.upper("a"), str.upper == str.upper, str.upper == str.lower)
print(
    repr(str.upper),
    repr("a".upper).startswith("<built-in method upper of str object at 0x"),
    len({str.upper, str.upper, str.lower}),
)
print(
    repr(P.named),
    repr(P(1).named),
    repr(P(1).double).startswith("<function P.double at 0x"),
    P(1).named == P(2).named,
    P(1).named == P.named,
)
print(
    P(1).double(3),
    [f(5) for f in (P(1).double, P(1).named, Q(1).named)],
    len({P.named, P(3).named, P.double, P(4).double}),
)
