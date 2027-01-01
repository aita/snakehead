# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Each kind of statement that stores in an object with a __setattr__
import functools, copy
def ro(self, n, v): raise AttributeError("ro " + n)
class A:
    __setattr__ = ro
class B:
    __setattr__ = lambda self, n, v: print("lam", n)
class C:
    def _no(self, *a): raise TypeError("immutable")
    __setattr__ = _no
    __delattr__ = _no
    x = 1
for o in A(), B(), C():
    try: o.x = 1
    except Exception as e: print(type(e).__name__, e)
try: del C().x
except TypeError as e: print(e)
class E:
    def __init__(this, a): this.a = a
    def __setattr__(this, n, v): super(E, this).__setattr__(n, v + 1)
print(E(1).a)
set_ = object.__setattr__
class F:
    def __init__(self): set_(self, "k", 5)
    def __setattr__(self, n, v): raise AttributeError
print(F().k)
f = F(); g = copy.copy(f); print(g.k)
class Ctx:
    def __enter__(self): return 5
    def __exit__(self, *a): pass
class L:
    def __init__(self): self.seen = []
    def __setattr__(self, n, v):
        if n != "seen": self.seen.append(n)
        super().__setattr__(n, v)
l = L()
with Ctx() as l.c: print(l.c)
l.a = l.b = 3
(l.d, l.e), [*l.f] = (1, 2), [3, 4]
l.a -= 1; l.lst = [1]; l.lst += [2]; l.lst[0] = 9
print(l.a, l.b, l.d, l.e, l.f, l.lst, l.seen)
def outer():
    class In:
        def __setattr__(self, n, v): print("in", n); object.__setattr__(self, n, v)
    x = In(); x.k = 1; return x
print(outer().k)
@functools.total_ordering
class T:
    def __init__(self, v): self.v = v
    def __setattr__(self, n, v): super().__setattr__(n, v)
    def __eq__(self, o): return self.v == o.v
    def __lt__(self, o): return self.v < o.v
print(T(1) >= T(0), max([T(1), T(4)], key=lambda t: t.v).v)
class N:
    def __setattr__(self, n, v):
        if hasattr(self, n): print("again", n)
        super().__setattr__(n, v)
n = N(); n.a: int = 1; n.a = 2
[setattr(n, k, 0) for k in "ab"]
print(vars(n))
