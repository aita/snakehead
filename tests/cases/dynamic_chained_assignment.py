# snakehead: mode=python
"""a = b = (1, x) without hints: one tuple, whatever takes it."""


def f(o, k):
    x = y = (k, 2)
    print(x is y)
    x = o
    y = o
    o.p = o.q = (1, "a")
    print(o.p is o.q)
    d = {}
    d["a"] = d["b"] = (1, 2.5)
    print(d["a"] is d["b"])
    a = d["c"] = 1.5
    print(a is d["c"], x is y)
    a = b = z = o.p = [1]
    print(a is b, z is b, o.p is a)
class C: pass
c = C()
f(c, 1)
c.x = "s"
g = c.x = (1, 2)
print(c.x is g, getattr(c, "x") is g)
