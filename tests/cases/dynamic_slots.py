# snakehead: mode=python
"""__slots__ in dynamic code: an object has those attributes alone, unless a class above it or its own has none; a slot that is
not set yet; a __dict__ among them."""
class S:
    __slots__ = ("a", "__p")
    k = 7
    def __init__(self, a): self.a = a; self.__p = 1
    def m(self): return self.__p
def f(o, n, x):
    try: setattr(o, n, x)
    except AttributeError as e: return str(e)
    return getattr(o, n)
def g(o, x):
    try: o.b = x
    except AttributeError as e: return str(e)
    return o.b
s = S(1)
print(f(s, "a", 2), f(s, "b", 1), f(s, "m", 1), f(s, "k", 1), g(s, 3), g(s, "x"), hasattr(s, "b"), s.m(), s.k, S.__slots__)
class T(S): pass
t = T("t"); print(g(t, 1), f(t, "z", 2), f(t, "a", 5), t.a, f(t, "m", 9), g(s, 4))
class U(S):
    __slots__ = ["c"]
    def __init__(self): super().__init__(9); self.c = 3
u = U(); print(g(u, 1), f(u, "c", "q"), f(u, "a", 0))
class E:
    __slots__ = ()
print(g(E(), 1), f(E(), "x", 1))
class M(E): pass
m = M(); print(g(m, 5), m.b)
class N:
    def __init__(self): self.a = 1
class O(N):
    __slots__ = ("d",)
o = O(); print(g(o, 5), f(o, "d", 1), f(o, "e", 1))
class D:
    __slots__ = "only"
d = D(); print(f(d, "only", 1), f(d, "o", 1))
try: print(D().only)
except AttributeError as e: print("AE")
import copy
q = copy.copy(s); print(q.a, g(q, 1))
class W:
    __slots__ = ("a", "__dict__")
    def __init__(self, a): self.a = a
def h(o, x): o.q = x; return o.q
print(h(W(1), 1), h(W(1), "a"))
