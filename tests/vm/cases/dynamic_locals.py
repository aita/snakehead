# SPDX-License-Identifier: MIT
# snakehead: mode=python
import os
# locals(), globals()[...] = v, and a variable that only functions bind
def f(a, b=2):
    c = 3
    return locals()
print(f(1))
x = 5
print("x" in globals(), globals()["x"])
def g(): return globals()["x"]
print(g())
globals()["y"] = 7
print(y)
name = "World"
print("Hello {name}".format(name=name))
def h(a, *args, k=1, **kw):
    "doc"
    b = a + 1
    if a > 1:
        return sorted(locals())
    with open(os.devnull) as fh:
        print(sorted(locals()))
    for i in range(1): print(sorted(locals()), "%(a)s-%(b)s" % locals())
    return "{a} {b} {k}".format(**locals())
print(h(2), h(1))
def setg():
    globals()["made"] = 3
    globals()["x"] += 1
setg(); print(made, x)
class Z:
    def m(self, v):
        d = locals(); d.pop("self"); return d
print(Z().m(4))
def f(a):
    if a: b = 1
    return locals()
print(f(1), f(0))
def outer(o, q):
    z = 1
    def inner(i):
        for k in range(i): w = k
        try: 1 / 0
        except ZeroDivisionError as e: r = locals()
        r.pop("e", None)
        return r, o
    def last(): return z
    return inner(2), locals()
r = outer(1, 2)
print(r[0], list(r[1]))
def gen():
    x = 1
    yield locals()
    y = 2
    yield locals()
print(list(gen()))
class C:
    def m(self, *a, k=3, **kw):
        n = [v for v in a]
        return {k: v for k, v in locals().items() if k != "self"}
print(C().m(1, 2, z=1))
def e(): return locals()
print(e())
def g2():
    global late
    late = 3
def r2(): return late
try: r2()
except NameError as e: print(e)
print("late" in globals())
g2(); print(late, r2(), "late" in globals())
