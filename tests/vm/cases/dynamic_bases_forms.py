# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The other rewritten forms in classes with several bases."""
class B:
    def __init__(self): self.x = 1; self.y = 2
    def drop(self): del self.x
class C:
    def h(self): return hasattr(self, "x")
class D(B, C): pass
d = D(); print(d.h(), d.x); d.drop(); print(d.h(), d.y)
try: d.x
except AttributeError as e: print(e)
del d.y
print(hasattr(d, "y"))
b = B(); b.drop(); print(hasattr(b, "x"))
class B2: x = 1
class C2:
    def __init__(self): self.x = 9
class D2(B2, C2): pass
d2 = D2(); print(d2.x); del d2.x; print(d2.x, D2.x)
try: del d2.x
except AttributeError as e: print(e)
class B3:
    __hash__ = None
class C3: 
    def __hash__(self): return 3
class D3(B3, C3): pass
class E3(C3, B3): pass
print(hash(E3()))
try: hash(D3())
except TypeError as e: print(e)
try: hash(B3())
except TypeError as e: print(e)
class B4:
    e = ...
    def f(self, x=...): return x is ... , self.e
class C4: 
    def f(self): return 0
class D4(B4, C4): pass
print(D4().f(), D4().f(1), D4.e is ..., D4.e)
def twice5(f):
    def g(*a): return f(*a) * 2
    return g
class B5:
    @staticmethod
    @twice5
    def s(x): return x + 1
    @classmethod
    @twice5
    def c(cls, x): return cls.__name__ + str(x)
class C5:
    def z(self): return 1
class D5(B5, C5): pass
print(D5.s(1), D5().s(2), B5.s(3), D5.c(1), B5.c(2), D5().c(3))
class B6:
    def f(self, xs):
        n = 0
        def g():
            nonlocal n
            for x in xs:
                n += x
                yield n
        r = list(g())
        return r, n
class C6: pass
class D6(B6, C6): pass
print(D6().f([1, 2]), B6().f([3]))
class B7:
    def f(self):
        for self.i in range(3): pass
        return self.i
class C7:
    def g(self): return self.i
class D7(B7, C7): pass
d7 = D7(); print(d7.f(), d7.g())
class B8:
    n: int = 1
    def inc(self): self.n += 1
class C8:
    n: int = 10
    m: str = "a"
class D8(B8, C8): pass
d8 = D8(); d8.inc(); print(d8.n, D8.n, d8.m); B8.n = 7; print(D8.n, D8().n); D8.n = 8; print(B8.n, D8().n, C8.n)
C8.m = "q"; print(d8.m)
class B9:
    """Bdoc"""
    def f(self):
        """fdoc"""
class C9: 
    """Cdoc"""
class D9(B9, C9): pass
print(D9.__doc__, B9.__doc__, C9.__doc__, D9.f.__doc__, D9().__doc__, type(D9()).__doc__, B9().__doc__, B9().f.__doc__, D9().f.__doc__)
for k in (B9, C9, D9): print(k.__doc__, k.__name__)
