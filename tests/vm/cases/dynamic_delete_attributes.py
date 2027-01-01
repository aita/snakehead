# SPDX-License-Identifier: MIT
# snakehead: mode=python
class C:
    k = 5
    def __init__(self, a, b=2):
        self.a = a
        self.b = b
        self.k = 7
    @property
    def p(self): return self._p
    @p.setter
    def p(self, v): self._p = v
    @p.deleter
    def p(self):
        print("deleting")
        del self._p
    def _q(self): return 1
    q = property(_q)
c = C(1)
print(c.a)
del c.a
print(hasattr(c, "a"), hasattr(c, "b"))
try: c.a
except AttributeError as e: print(e)
try: del c.a
except AttributeError as e: print(type(e).__name__)
c.a = 9; print(c.a)
del c.k; print(c.k)
c.z = 1; delattr(c, "z"); print(hasattr(c, "z"))
c.p = 3; print(c.p); del c.p; print(hasattr(c, "p"))
try: del c.q
except AttributeError as e: print(e)
def f(o, n):
    delattr(o, n)
c.w = [1]
f(c, "w"); print(hasattr(c, "w"))
class Cache:
    def __init__(self): self.v = None
    def reset(self):
        if hasattr(self, "_c"): del self._c
    def get(self):
        if not hasattr(self, "_c"): self._c = 42
        return self._c
h = Cache(); h.reset(); print(h.get()); h.reset(); print(hasattr(h, "_c"))
