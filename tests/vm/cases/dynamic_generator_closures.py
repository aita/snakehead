# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Closures made in generator expressions and in nested generator functions, which share the loop's variable
import contextlib


def first(n):
    return (lambda: x + n for x in range(n) if x != 1)


print([h() for h in first(4)])


def outer():
    def g(xs):
        for a, b in xs:
            yield lambda: (a, b)
        for i, (c, d) in enumerate(xs):
            yield lambda: (i, c, d)
        try:
            raise ValueError("v")
        except ValueError as e:
            k = e
            yield lambda: str(k)
        a = "changed"

    return g


fs = list(outer()([(1, 2), (3, 4)]))
print([f() for f in fs])


@contextlib.contextmanager
def cm():
    yield 5


def outer2():
    def g():
        with cm() as v:
            yield lambda: v
        with cm() as v:
            yield lambda: v + 1

    return g()


print([f() for f in outer2()])

g = (lambda: x for x in range(3))
print(next(g)())
fs = list(g)
print([f() for f in fs])
g = (lambda: x for x in range(5) if (lambda: x % 2)())
print(next(g)(), next(g)())
g = (lambda: (x, y) for x in range(2) for y in range(2))
print([f() for f in g])
g = (lambda: (x, y) for x in range(2) for y in range(2))
print([f() for f in list(g)])


def h():
    yield 1
    yield 2


def lazily():
    for x in h():
        yield lambda: x


print([f() for f in list(lazily())])


def k():
    out = []
    for x in h():
        out.append(lambda: x)
    return out


print([f() for f in k()])
