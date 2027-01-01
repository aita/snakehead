# SPDX-License-Identifier: MIT
# snakehead: mode=python
# __setattr__, __delattr__ and __getattr__ that a dict's methods are; classes with one each beside each other
class Attr(dict):
    def __getattr__(self, n):
        try: return self[n]
        except KeyError: raise AttributeError(n) from None
    def __setattr__(self, n, v): self[n] = v
    def __delattr__(self, n):
        try: del self[n]
        except KeyError: raise AttributeError(n)
a = Attr(x=1); a.y = 2; del a.x; print(a, a.y, hasattr(a, "x"))
try: del a.zzz
except AttributeError as e: print("no", e)
class Attr2(dict):
    __getattr__ = dict.get
    __setattr__ = dict.__setitem__
    __delattr__ = dict.__delitem__
b = Attr2(); b.q = 1; print(b, b.q, b.nope); del b.q; print(b)
class Prop:
    def __init__(self): self._v = 0; self.log = 1
    @property
    def v(self): return self._v
    @v.setter
    def v(self, x): self._v = x + 100
    def __setattr__(self, n, x):
        if not hasattr(self, n) and n not in ("_v", "log"): raise AttributeError("unknown " + n)
        super().__setattr__(n, x)
p = Prop(); p.v = 1; print(p.v)
try: p.nope = 1
except AttributeError as e: print(e)
class Del:
    def __init__(self): self.a = 1; self.b = 2
    def __delattr__(self, n): print("del", n); super().__delattr__(n)
d = Del(); del d.a; print(vars(d), hasattr(d, "a")); delattr(d, "b"); print(vars(d))
try: del d.b
except AttributeError as e: print(e)
class Locked:
    _locked = False
    def __init__(self, **kw):
        for k, v in kw.items(): setattr(self, k, v)
        self._locked = True
    def __setattr__(self, k, v):
        if self._locked: raise TypeError("locked")
        self.__dict__[k] = v
l = Locked(a=1, b=2); print(l.a, l.b, l._locked)
try: l.a = 2
except TypeError as e: print(e)
class C:
    def __setattr__(self, k, v):
        print("C", k); return super().__setattr__(k, v)
class M:
    def __setattr__(self, k, v):
        print("M", k); super().__setattr__(k, v)
class D(M, C): pass
x = D(); x.a = 1; print(x.a)
