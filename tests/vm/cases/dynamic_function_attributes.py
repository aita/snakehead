# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Attributes that a program gives its functions: a decorator's, a closure's own, a method's (snakehead::dyn::function_dict)
import functools
routes = []
def route(path):
    def deco(fn):
        fn.path = path
        fn.tags = ["t"]
        routes.append(fn)
        return fn
    return deco
@route("/a")
def a(): return "A"
@route("/b")
def b(): return "B"
print([(r.path, r.tags, r()) for r in routes], a.path, b.path)
def counted(fn):
    @functools.wraps(fn)
    def w(*args):
        w.calls += 1
        return fn(*args)
    w.calls = 0
    return w
@counted
@route("/c")
def c(x): return x
c(1); c(2)
print(c.calls, c.__name__, c.path, c.__wrapped__.path, hasattr(c, "nope"), getattr(c, "nope", "d"))
class V:
    def m(self): return 1
    @counted
    def n(self): return 2
    m.short = "mm"
v = V(); v.n(); v.n(); V.n(v)
print(V.n.calls, v.n.calls, V.m.short, v.m.short)
V.m.extra = 5; print(v.m.extra)
try: v.m.x = 1
except AttributeError as e: print(e)
def mk():
    def f(): return f.k
    f.k = 1
    return f
f1, f2 = mk(), mk(); f1.k = 9
print(f1(), f2(), vars(f1), f2.__dict__)
f1.__name__ = "renamed"; f1.__doc__ = "D"; print(f1.__name__, f1.__doc__)
del f1.k
try: f1()
except AttributeError as e: print(e)
def reset(): return "r"
c.reset = reset; print(c.reset())
g = a; g.zz = 3; print(a.zz)
def plain(x): return x
plain.n = 0
def use(fn): fn.n += 1; return fn.n
print(use(plain), plain.n, use(plain), plain.n)
