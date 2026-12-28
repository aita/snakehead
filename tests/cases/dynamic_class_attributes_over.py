# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""C.n = v over a property, and a method, of the class above; a special name and an attribute given where the program does not run."""
import sys

class P:
    @property
    def a(self): return 1
    @property
    def b(self): return 2
    def m(self): return "m"
class Q(P): pass
class R(P): pass
Q.a = 5; Q.b = 6; Q.m = 7
print(Q().a, Q().b, Q().m, P().a, P().b, P().m(), R().a, R().b, R().m(), Q.a)
def of(o): return o.a, o.b
print([of(o) for o in (P(), Q(), R())])
class T(Q): pass
print(T().a, T().b)


class Set:
    @property
    def a(self): return 1
    @a.setter
    def a(self, v): print("set", v)
class Plain(Set): pass
class Body(Set):
    a = 5
q = Plain(); print(q.a); q.a = 9
Plain.a = 5
q.a = 3; print(q.a, Plain().a, Set().a)
b = Body(); b.a = 4; print(b.a, Body.a)
def store(o): o.a = 7; return o.a
print(store(Plain()), store(Body()), store(Set()))

class Shown:
    def __init__(self, x): self.x = x
class E:
    def __init__(self, x): self.x = x
class H: pass
if sys.platform == "win32":
    Shown.__repr__ = lambda self: "x"
    Shown.__str__ = lambda self: "s"
    E.__eq__ = lambda self, o: True
    E.__hash__ = lambda self: 1
    H.__len__ = lambda self: 0
    H.__bool__ = lambda self: False
    H.__getitem__ = lambda self, i: 0
    H.__call__ = lambda self: 0
    H.__iter__ = lambda self: iter([])
    H.__contains__ = lambda self, x: True
    H.__add__ = lambda self, x: 1
a, b = E(1), E(1)
print(repr(Shown(1)).startswith("<__main__.Shown object"), str(Shown(1))[:12], a == b, a != b, a == a, len({a, b}), bool(H()), callable(H()))
for f in (lambda: len(H()), lambda: H()[0], lambda: list(H()), lambda: H() + 1):
    try: print(f())
    except TypeError as e: print("TypeError")


class S:
    __slots__ = ("a",)
s = S(); s.a = 2; print(s.a)
if sys.platform == "win32": S.a = 4
print(hasattr(S(), "a"))
