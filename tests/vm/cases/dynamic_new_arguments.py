# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What object.__new__ says of arguments, and a __new__ without any."""
class R: pass
class K(R):
    def __new__(cls, *a): return super().__new__(cls)
class I(R):
    def __init__(self, x): self.x = x
class X(K):
    def __new__(cls, *a): return super().__new__(cls, *a)
class J:
    def __new__(cls, *a, **k): return super().__new__(cls, *a, **k)
class JJ(I, J): pass
def t(f):
    try: return type(f()).__name__
    except TypeError as e: return str(e)
print(t(lambda: R(1)), t(lambda: R()), t(lambda: K(1)), t(lambda: I(1)), t(lambda: X(1)), t(lambda: J()))
print(t(lambda: J(1)), "|", t(lambda: J(a=1)), "|", t(lambda: R(b=1)), "|", t(lambda: JJ(3)))
def m(k, *a): return k(*a)
print(t(lambda: m(R, 1)), t(lambda: m(J, 1)), t(lambda: m(I, 1)))
class Q(object):
    def __new__(cls, v): return object.__new__(cls, v)
print(t(lambda: Q(1)))
class Other2:
    def __new__(cls, n):
        if n: return 42
        return super().__new__(cls)
class Pair2:
    def __new__(cls, a, b=2):
        o = super().__new__(cls)
        o.a = a
        o.b = b
        return o
    def total(self): return self.a + self.b
class Kid2(Pair2):
    def __init__(self, a, b=3): self.c = a * 2
x2 = Other2(1)
y2 = Other2(0)
print(x2 + 1, type(y2).__name__)
p2 = Pair2(1.5); q = Pair2("s", "t"); r = Kid2(4, b=5)
print(p2.total(), q.total(), r.total(), r.c)
ks2 = [Pair2, Kid2]
for k in ks2: print(k(1, 2).total())
def f2(k, *a): return k(*a)
z2 = f2(Pair2, [1], [2]); print(z2.total())
class Swap2:
    def __new__(cls): return [1, 2]
s2 = Swap2(); s2.append(3); print(s2)
class W2:
    def __new__(cls, v): return v
w2 = W2("a"); w2 = W2(3); print(w2 + "b", w2 + 4)
class Bare:
    def __new__(cls):
        print("Bare.new")
        return super().__new__(cls)
Bare()
class Started(Bare):
    def __init__(self): print("Started.init")
Started()
class Two:
    def __new__(cls, a, b=2):
        o = super().__new__(cls); o.a = a; o.b = b; return o
    def __eq__(self, o): return self.a == o.a
    def __repr__(self): return f"Two({self.a}, {self.b})"
print([Two(1), Two(b=3, a=4)], Two(1) == Two(1), sorted([Two(3), Two(2)], key=lambda p: p.a), list(map(Two, [1, 2])))
class Maybe:
    def __init__(self, v): self.v = v
    def __new__(cls, v): 
        if v < 0: return None
        return super().__new__(cls)
print(Maybe(1).v, Maybe(-1))
try:
    x = Maybe(-1); x.v
except AttributeError as e: print(e)
def mk():
    class In:
        def __new__(cls, *a):
            print('in')
            return super().__new__(cls)
    return In
Local = mk(); Local(); print(type(Local()).__name__)
class Out:
    class Inner:
        def __new__(cls): print("inner"); return object.__new__(cls)
Out.Inner(); print(type(Out().Inner()).__name__)
