# SPDX-License-Identifier: MIT
# snakehead: mode=python
def f():
    n = 0
    def g():
        nonlocal n
        n += 1
        yield n
        n += 1
        yield n
    n = 5
    return list(g()), n
print(f())
def late():
    def a():
        yield from b()
        yield x
    def b(): yield 1
    x = 3
    return list(a())
print(late())
def tree(depth):
    def walk(d):
        yield d
        if d: yield from walk(d - 1)
    return list(walk(depth))
print(tree(3))
def loop():
    gs = []
    for i in range(3):
        def g(): yield i
        gs.append(g)
    return [list(g()) for g in gs]
print(loop())
def param(a, b=2, *c):
    a = a + 1
    trace = []
    def g():
        nonlocal b
        for k in (a, b, *c):
            trace.append(k)
            yield k
        b = "set"
    r = list(g())
    trace = trace + ["end"]
    return r, trace, b
print(param(1, 5, 6))
def deep():
    x = 1
    def mid():
        def g():
            nonlocal x
            x += 1
            yield x
        return g
    r = list(mid()()); x += 10
    return r, list(mid()()), x
print(deep())
def unset():
    def g(): yield y
    try: next(g())
    except NameError as e: print(e)
    y = 1
    return next(g())
print(unset())
class C:
    def m(self, n):
        total = 0
        def g():
            nonlocal total
            for i in range(n):
                total += i
                yield self, total
        out = [t for _, t in g()]
        return out, total
print(C().m(4))
