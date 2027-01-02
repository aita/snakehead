# SPDX-License-Identifier: MIT
# snakehead: mode=python
# staticmethod(f) and classmethod(f) as values of a class's body, and functions that the body itself calls
def f(x): return x + 1
def g(cls, y): return (cls.__name__, y)
class A:
    s = staticmethod(f)
    c = classmethod(g)
    t = staticmethod(lambda x: x * 2)
print(A.s(1), A().s(2), A.c(3), A().c(4), A.t(5))
h = staticmethod(f)
print(h(1))
class B:
    def _get(self): return 7
    p = property(_get)
    def helper(x): return x * 3
    k = helper(4)
print(B().p, B.k)
class A2:
    def log(f):
        "decorates"
        def w(self, *a):
            print("call", f.__name__)
            return f(self, *a)
        return w
    @log
    def m(self, x): return x + self.n
    @log
    def k(self): return 9
    n = 3
    def mk(a, b=2): return a * b
    table = {"x": mk(2), "y": mk(3, b=5)}
a = A2(); print(a.m(1), a.k(), A2.table, A2.log.__doc__)
print(A2.log(lambda s: 5)(a) if False else 1)
