# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""__new__ in a mixin: class methods that make objects, and keyword arguments."""
class M:
    count = 0
    def __new__(cls, *a, **k):
        o = super().__new__(cls)
        o.serial = M.count
        M.count += 1
        return o
    @classmethod
    def make(cls, *a): return cls(*a)
    def again(self): return type(self)(self.x)
class A:
    def __init__(self, x): self.x = x
class D(M, A): pass
class E(A, M): pass
d = D.make(3); e = E.make(4)
print(d.x, d.serial, e.x, e.serial, d.again().x, e.again().serial, M.count, D.count)
class K:
    def __new__(cls, *, k=1): o = super().__new__(cls); o.k = k; return o
    def __init__(self, *, k=1): self.j = k + 1
class L: pass
class KL(L, K): pass
print(KL(k=4).k, KL(k=4).j, KL().j)
try: KL(3)
except TypeError as e: print("te")
