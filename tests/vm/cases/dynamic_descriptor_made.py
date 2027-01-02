# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Descriptors that a function of the program gives to the body of a class
class D:
    def __init__(self, v=42): self.v = v
    def __set_name__(self, o, n): self.n = n
    def __get__(self, ob, cls=None): return (self.n, self.v, ob is None)
class W(D):
    def __set__(self, ob, v): self.v = v
class Lazy:
    def __init__(self, f): self.f = f
    def __get__(self, ob, cls=None): return self.f(ob) + 1
def make(v=1): return D(v)
def held(v):
    d = W(v)
    return d
def either(a): return D(7) if a else 5
def through(): return make(9)
def lazy(f): return Lazy(f)
short = lambda: D("s")
class C:
    a = make()
    b = held(2)
    c = either(True)
    d = either(False)
    e = through()
    f = short()
    g = len("abc")
    @lazy
    def h(self): return 10
c = C()
print(c.a, c.b, c.c, c.d, c.e, c.f, c.g, c.h)
c.b = 8; c.a = 3; c.d = 6
print(c.b, c.a, c.d, C().d, C.a, C.d)
def t():
    def inner(): return D("in")
    class E:
        p = inner()
    print(E().p)
t()
class Sub(C): pass
print(Sub().a, Sub().d)
