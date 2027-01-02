# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Every question whether an object is of a class that is one of several bases."""
class A:
    n = 1
    def a(self): return "a"
class C: pass
class D(A, C):
    kind = A
    def me(self): return isinstance(self, self.kind), isinstance(self, type(self).kind), isinstance(self, D.kind)
B = A
KINDS = (A, int)
print(isinstance(D(), B), issubclass(D, B), isinstance(D(), KINDS), D().me(), B is A)
def f(x):
    Z = A
    return isinstance(x, Z), issubclass(type(x), Z)
print(f(D()), f(C()))
def g(x, z=A): return isinstance(x, z)
print(g(D()), g(C()))
def h(x):
    match x:
        case A(): return 1
        case _: return 2
print(h(D()), h(A()), h(C()))
B.n = 5
print(A.n, D.n, D().n)
for Q in (A, C):
    print(isinstance(D(), Q), Q())if False else print(isinstance(D(), Q))
class Holder: pass
o = Holder(); o.k = A
print(isinstance(D(), o.k), any(isinstance(D(), t) for t in [int, A]))
def u(x): return isinstance(x, A | int), isinstance(x, (int, (str, A)))
print(u(D()), u(C()), u(3))
def m(x):
    if type(x) is A: return "A"
    return "other"
print(m(D()), m(A()), A.a(D()), B.a(D()))
print(D().__class__, repr(A), A.__name__, A.__qualname__)
