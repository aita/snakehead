# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Attributes given to functions, and their __doc__.
import functools
def f(x):
    "Doc of f."
    f.calls += 1
    return x
f.calls = 0
f(1); f(2); print(f.calls, f.__name__, f.__doc__, hasattr(f, "zz"), getattr(f, "tag", None))
f.tag = ["a"]; f.tag.append("b"); print(f.tag, f(3), [g(4) for g in (f,)], f.calls)
def counter():
    def inc():
        inc.n += 1
        return inc.n
    inc.n = 10
    return inc
a, b = counter(), counter(); a(); a(); b(); print(a.n, b.n, a(), a is b)
def deco(tag):
    def d(fn):
        @functools.wraps(fn)
        def w(*a, **k): "w doc"; return (tag, fn(*a, **k))
        w.tag = tag; w.original = fn
        return w
    return d
@deco("T")
def g(x, y=1):
    """G doc."""
    return x + y
print(g(1), g(1, y=5), g.tag, g.original(2), g.__name__, g.__doc__, g.__wrapped__(3))
def reg(fn): reg.all.append(fn.__name__); return fn
reg.all = []
@reg
def h1(): pass
@reg
def h2(): "two"
print(reg.all, h1.__doc__, h2.__doc__)
def fact(n): return 1 if n < 2 else n * fact(n - 1)
fact.memo = True; print(fact(6), fact.memo)
class K:
    def m(self): "m doc"; return 1
print(K().m())
try: print(f.nope)
except AttributeError as e: print(e)
def handler(e): return handler.table.get(e, handler.default)(e)
handler.table = {"x": lambda e: "X"}; handler.default = str.upper
print(handler("x"), handler("other"))


def plain(x): return x
def outer():
    def plain(y): return y * 2
    plain.k = 1
    return plain
print(plain(1), outer()(4), outer().k)
setattr(plain, "z", 3); print(plain.z, plain(2))
for q in (plain, outer()): q.seen = 1; print(q.seen)
