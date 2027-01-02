# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What a function within reads is the variable of the function around it, assigned below the def that reads it or not at all;
# and a hinted name or a def in a branch.
n = 7


def f():
    def g():
        return n + 1
    r = []
    for i in range(3):
        n = i
        r.append(g())
    return r


def g(q):
    k = lambda: n
    if q:
        n = 2
    return k()


def h():
    fs = [lambda: len(z) for _ in range(2)]
    len = str
    z = [1]
    return fs[0]()


def nested():
    def a():
        def b():
            return n
        return b()
    n = "own"
    return a()


def comp():
    return [n for i in range(2)], [n for n in range(2)]


print(f(), nested(), comp(), h())
for q in (1, 0):
    try:
        print(g(q))
    except NameError as e:
        print(type(e).__name__, e)


def counted(i):
    if i > 1:
        def n(k):
            if k == 0:
                raise ValueError(k)
            return n(k - 1)
        print(n.__name__, n.__qualname__)
    return n(2)


def either(i):
    if i:
        def n():
            return 1
    else:
        def n():
            return 2
    return n()


def mutual(i):
    def a():
        return b()

    def b():
        return 3
    return a()


def loop(xs):
    for v in xs:
        t: int = v * 2
        if t > 4:
            u: int = t
    return t, u


def cl(i):
    if i:
        t: int = 4

    def show():
        return t
    return show()


def bare(i):
    t: int
    if i:
        t = 5
    return t


def redo(i):
    t = 3
    t: int
    return t


for a in (0, 5):
    for fn in (counted, either, mutual, cl, bare, redo):
        try:
            print(fn(a))
        except NameError as e:
            print(type(e).__name__, e)
        except ValueError as e:
            print(e, 'raised')
for xs in ([], [1], [3, 4]):
    try:
        print(loop(xs))
    except UnboundLocalError as e:
        print(e)
