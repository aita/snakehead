# snakehead: mode=python
# Decorated methods: over a plain method, under one, of a class whose module has one of the same name, in an Enum, of a class in a class.
import enum
import dyndecorated_lib as lib
from functools import cached_property as cp
def d(f):
    def w(*a, **k): return ("d", f(*a, **k))
    return w
class B:
    def area(self): return 0
    def show(self): return self.area()
class S(B):
    @d
    def area(self): return 4, super().area()
class T(S):
    def area(self): return "T", super().area()
print(S().show(), T().show(), B().show())
class C(lib.C):
    @d
    def go(self, n=2): return "sub", super().go(n)
    @d
    def area(self): return "area"
print(C().go(), C().show(), lib.C.go(C(), 1), lib.C().go())
class Q(lib.Alone): pass
print(Q().go(), Q().go(), lib.C().x)
class Color(enum.Enum):
    RED = 1
    BLUE = 2
    @d
    def hi(self): return self.name
print(len(Color), Color.RED.hi(), list(Color))
class P:
    n = 0
    @cp
    def v(self): P.n += 1; return P.n
p = P(); print(p.v, p.v, P.n)
class Outer:
    class In:
        @d
        def z(self): return "z"
print(Outer.In().z())
class U:
    seen = []
    @seen.append
    def _(self): return 1
    @seen.append
    def _(self): return 2
print(len(U.seen))
def cache(f):
    def w(*a): return "mine", f(*a)
    return w
class V:
    @cache
    def m(self): return 1
print(V().m())
try: C().go(1, 2, 3)
except TypeError as e: print(e)
