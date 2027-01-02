# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What stands in a class's body: `...`, a first parameter of any name, staticmethod() and classmethod() called, a function that the body calls, s = super() (Syntax.Class_forms)
class E1(Exception): ...
class A:
    ...
    def f(self): ...
class B:
    "doc"
    x = 1
    print("body")
    if x: y = 2
    for i in range(2): pass
    try: z = 1 // 1
    except Exception: z = 0
    def m(self): return self.y
print(B.y, B().m(), B.i, B.z)
class C:
    names = ["a", "b"]
    table = {n: len(n) for n in names}
    lookup = dict(zip(names, range(2)))
print(C.table, C.lookup)
class A2:
    def __init__(this, x): this.x = x
    def get(me): return me.x
    def add(s, o): return A2(s.x + o.x)
    @property
    def dbl(it): return it.x * 2
class P:
    def show(selfish, *, k=1): return k
print(A2(1).get(), A2(2).add(A2(3)).x, A2(4).dbl, P().show(k=3))
class A3:
    def f(self, x): return x
    @classmethod
    def c(cls): return cls.__name__
    @property
    def p(self): return "A.p"
class B3(A3):
    def f(self, x):
        s = super()
        return s.f(x) + super(B3, self).f(1)
    @classmethod
    def c(cls): return "B3" + super().c()
    @property
    def p(self): return "B3" + super().p
    def g(self): return [super(B3, self).f(i) for i in range(2)]
print(B3().f(2), B3.c(), B3().p, B3().g(), A3.f(B3(), 9))
