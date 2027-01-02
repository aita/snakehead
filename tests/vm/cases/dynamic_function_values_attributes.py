# SPDX-License-Identifier: MIT
# snakehead: mode=python
# The same of a module's function that is also a value, and __module__, __func__, __self__
def f(x):
    "doc"
    f.count += 1
    return x
f.count = 0
f(1); f(2)
print(f.count, f.__name__, f.__doc__, f.__module__, f.__qualname__, hasattr(f, "zz"))
f.tags = ["a"]
print(f.tags, getattr(f, "nope", None), f.__dict__)
def deco(fn):
    def w(*a, **k):
        w.calls += 1
        return fn(*a, **k)
    w.calls = 0
    w.__name__ = fn.__name__
    w.orig = fn
    return w
@deco
def g(a, b=2): return a + b
g(1); g(2, b=3)
print(g.calls, g.__name__, g.orig(5))

class A:
    def m(self): "md"; return 1
print(A.m.__name__, A.m.__doc__, A().m.__name__, A().m.__func__ is A.m, A().m.__self__.__class__.__name__)
def counted(fn):
    def w(*args):
        w.calls += 1
        return fn(*args)
    w.calls = 0
    return w
class V:
    @counted
    def n(self): return 2
def t(f):
    try: print(f())
    except Exception as e: print(type(e).__name__, e)
v = V()
t(lambda: v.n())
t(lambda: V.n(v))
t(lambda: v.n.calls)
t(lambda: V.n.calls)
x = V.n
t(lambda: x.calls)
t(lambda: x == V.n)
t(lambda: {x: 1}[V.n])
class U:
    def m(self): return 1
    m.short = "mm"
t(lambda: U.m.short)
def f6(x):
    f6.count += 1
    return x
f6.count = 0
f6(1)
print(f6.count, [f6][0].count)
import functools
def f7(x): return x
def g7(x): return x
def mk(n):
    def w(x): return x + n
    return w
a7 = mk(1); b7 = mk(1); c7 = a7
d = {f7: "f7", a7: "a7", b7: "b7"}
print(d[f7], d[a7], d[b7], d[c7], a7 is c7, a7 == b7, f7 is f7, f7 == g7, len({f7, f7, a7, b7, c7}))
hs = [f7, a7]; print(hs[0] is f7, hs[1] is a7, d.get(g7))
class A7:
    def m(self): return 1
print(A7.m is A7.m, {A7.m: 2}[A7.m], (lambda: 1) == (lambda: 1))
def deco(fn):
    @functools.wraps(fn)
    def w(*a7): return fn(*a7)
    return w
@deco
def h7(x): return x
k = h7; print({h7: 1}[k], h7 is k, h7.__name__, h7.__wrapped__ is not None)
def mk2():
    def w2(x): return x
    return w2
p, q = mk2(), mk2(); print(p is q, p == q, len({p, q}))
