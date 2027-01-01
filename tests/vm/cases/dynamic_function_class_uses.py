# snakehead: mode=python
"""Uses of classes in functions: sorted, copied, called, subscripted, as decorators and context managers, with the self of the method around."""
import copy, functools
def reg(n):
    class H:
        def __init__(self, x): self.x = x
        def m(self): return self.x + n
        @property
        def p(self): return n
        @staticmethod
        def s(a): return a
        @classmethod
        def c(cls): return cls.__name__
        def __getattr__(self, k): return (k, n)
        def __call__(self): return n
        def __bool__(self): return n > 1
        def __getitem__(self, i): return i * n
        def __contains__(self, i): return i == n
        def __lt__(self, o): return self.x < o.x
    hs = [H(i) for i in (3, 1, 2)]
    return sorted(hs), H.s(4), H.c(), H.m(hs[0]), (lambda: H(9))()
for n in (1, 2):
    a, s, c, m, k = reg(n)
    print([h.x for h in a], s, c, m, k.m(), k.p, k.zz, k(), bool(k), k[3], n in k, 5 in k, vars(k), hasattr(k, "q"))
def gen(n):
    class G:
        def run(self):
            for i in range(n):
                yield i, n
        async def co(self): return n
    g = G()
    yield from g.run()
    yield next(G().run(), None)
print(list(gen(2)), list(gen(1)))
def rec(d):
    class R:
        def __init__(self, kids): self.kids = kids
        def total(self): return d + sum(k.total() for k in self.kids)
    return R([rec(d - 1)] if d else [])
print(rec(3).total())
def rebind(x):
    class C:
        def m(self): return x
    c = C()
    x += 1
    r = [c.m()]
    x = "z"
    r.append(c.m()); r.append(C().m())
    del r[0]
    return r
print(rebind(1), rebind(5))
def lam(n):
    class L:
        def fs(self): return [lambda k=j: k + n for j in range(2)], {j: n for j in range(2)}
    fs, d = L().fs()
    return [f() for f in fs], d
print(lam(1), lam(2))
def deepcopy(n):
    box = [n]
    class C:
        def __init__(self): self.a = [1]
        def add(self): box.append(1); return box
    c = C(); d = copy.deepcopy(c); d.a.append(2); d.add()
    return c.a, d.a, box, c.add()
print(deepcopy(0), deepcopy(1))
def eqd(n):
    class C:
        def __init__(self, v): self.v = v
        def __eq__(self, o): return self.__dict__ == o.__dict__
        def m(self): return n
    return C(1) == C(1), C(1) == C(2), C(1).m(), str(vars(C(3)))
print(eqd(1), eqd(2))
def withargs(n):
    class C:
        def __init__(self, *args, **kw): self.t = args, kw, n
    a = (1, 2); k = {"z": 3}
    return C(*a, **k).t, C().t, C(1, q=2).t
print(withargs(1), withargs(2))

class Server:
    def __init__(self, name): self.name = name; self.got = []
    def handler(self):
        outer = self
        class Handler:
            def handle(self, x): outer.got.append((outer.name, x)); return self
            def server(self): return outer
        return Handler()
s, t = Server("s"), Server("t")
hs, ht = s.handler(), t.handler()
hs.handle(1).handle(2); ht.handle(3)
print(s.got, t.got, hs.server() is s, ht.server() is t)

import functools, time
def retry(times):
    def deco(fn):
        class Caller:
            calls = 0
            def __init__(self):
                functools.update_wrapper(self, fn) if False else None
                self.n = 0
            def __call__(self, *a, **k):
                last = None
                for i in range(times):
                    self.n += 1
                    try: return fn(*a, **k)
                    except ValueError as e: last = e
                raise last
        return Caller()
    return deco
@retry(3)
def flaky(xs):
    xs.append(1)
    if len(xs) < 3: raise ValueError("few")
    return len(xs)
@retry(1)
def bad(): raise ValueError("bad")
print(flaky([]), flaky.n)
try: bad()
except ValueError as e: print(e, bad.n)
def swap(obj, name, value):
    class Swap:
        def __enter__(self):
            self.old = getattr(obj, name)
            setattr(obj, name, value)
        def __exit__(self, *e):
            setattr(obj, name, self.old)
    return Swap()
class O: v = 1
o = O(); o.v = 1
with swap(o, "v", 2):
    with swap(o, "v", 3): print(o.v)
    print(o.v)
print(o.v)

