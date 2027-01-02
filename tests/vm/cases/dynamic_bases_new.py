# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""__new__ in classes with several bases: before, after and in the class that has them."""
class M:
    def __new__(cls, *a):
        print("M.new", cls.__name__, a)
        return super().__new__(cls)
    def m(self): return "m"
class A:
    def __init__(self, x): self.x = x
class D(M, A): pass
d = D(3); print(d.x, d.m(), type(d).__name__, isinstance(d, M), isinstance(d, A))
print(M().m())
class M2:
    def __new__(cls, *a):
        print("M.new", cls.__name__, a)
        return super().__new__(cls)
class A2:
    def __init__(self, x): self.x = x
class D2(A2, M2): pass
d2 = D2(3); print(d2.x, type(d2).__name__, isinstance(d2, M2))
class M3:
    def m(self): return "m"
class A3:
    def __init__(self, x): self.x = x
class D3(A3, M3):
    def __new__(cls, *a):
        print("D.new", a)
        return super().__new__(cls)
d3 = D3(3); print(d3.x, d3.m())
k3 = D3
print(k3(4).x)
class R4:
    def __new__(cls, *a):
        print("R.new"); return super().__new__(cls)
class A4(R4):
    def __new__(cls, *a):
        print("A.new"); return super().__new__(cls)
class B4(R4):
    def __new__(cls, *a):
        print("B.new"); return super().__new__(cls)
    def __init__(self, *a): print("B.init", a)
class D4(A4, B4): pass
D4(1)
A4(); B4()
class A5:
    def a(self): return "a"
class B5:
    def b(self): return "b"
class D5(A5, B5): pass
class E5(D5):
    def __new__(cls, n):
        o = super().__new__(cls); o.n = n; return o
e5 = E5(5); print(e5.n, e5.a(), e5.b())
print(D5().a())
class M6:
    def __new__(cls, *a):
        print("M.new"); return super().__new__(cls)
class A6:
    def f(self): return 1
class D6(A6, M6): pass
for k in [D6, A6, M6]: print(type(k()).__name__)
class Single7:
    _i = None
    def __new__(cls, *a, **k):
        if cls._i is None: cls._i = super().__new__(cls)
        return cls._i
class Conf7:
    def __init__(self): self.v = 1
class D7(Single7, Conf7): pass
print(D7() is D7(), D7().v)
class Reg8:
    made = []
    def __new__(cls, *a, **k):
        o = super().__new__(cls)
        cls.made.append(cls.__name__)
        return o
class P18(Reg8):
    def __init__(self, a): self.a = a
class Mx8:
    tag = "t"
    def show(self): return self.tag, self.a
class K8(Mx8, P18):
    def __init__(self, a, b): super().__init__(a); self.b = b
class K28(P18, Mx8): pass
print(K8(1, 2).show(), K28(3).show(), K8(1, b=5).b, Reg8.made)
print(isinstance(K8(1, 2), Reg8), Reg8.made is K8.made)
class Other8:
    def __new__(cls, *a): return "str"
class K38(Mx8, Other8): pass
print(K38(), K38(1).upper())
try: K8(1)
except TypeError as e: print("te")
class A9:
    def __new__(cls, x):
        o = object.__new__(cls); o.x = x; return o
    def __init__(self, x): self.i = x
class B9:
    def __new__(cls, x): 
        o = super().__new__(cls, x + 1); return o
class D9(B9, A9):
    def __new__(cls, x):
        o = B9.__new__(cls, x * 10); o.d = 1; return o
    def __init__(self, x): A9.__init__(self, x + 5)
d9 = D9(3); print(d9.x, d9.i, d9.d)
try: B9(1)
except TypeError as e: print("te")
