# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A class of several bases by a value: isinstance(), its methods, its attributes."""
class A:
    n = 0
    xs = []
    def __init__(self, v=1):
        self.p = v
        self.q = "q"
    def a(self, k=2): return ("A.a", self.p, k)
    @classmethod
    def make(cls): return cls.__name__
    @staticmethod
    def st(x): return x * 2
class C:
    def __init__(self):
        self.z = 1.5
    def c(self): return ("C.c", self.z)
class D(A, C):
    def __init__(self):
        A.__init__(self, 5)
        C.__init__(self)
        self.w = A.make(), A.st(4)
reg = {"a": A, "c": C}
A.n = 4
A.n += 1
print(A.n, D.n, D().n, A.xs is D.xs)
d = D()
for name in reg:
    k = reg[name]
    print(name, k.__name__, isinstance(d, k), issubclass(D, k), type(d) is k, d.w)
k = reg["a"]
print(k.a(d), k.a(d, k=7), k.a(k(3)), A.a(d), k().q, k)
print(isinstance(d, (int, k)), isinstance(3, (k, int)), issubclass(k, k), issubclass(C, (k,)))
setattr(k, "n", 9)
print(A.n, D.n, D().n)
k.n += 1
print(A.n, D.n, D().n)
D.n = 100
A.n = 1
print(A.n, D.n, D().n)
def pick(flag): return A if flag else C
print(pick(True) is A, pick(False) == C, pick(True) in [A], {A: 1}[A], hash(A) == hash(pick(True)))
def ask(x, cls=A):
    if isinstance(x, cls):
        return x.a()
    return None
print(ask(d), ask(A()), ask(C()), ask(4))
try:
    raise TypeError(A)
except (TypeError, ValueError) as e: print(e)
print([c.__name__ for c in (A, C, D) if issubclass(D, c)])
print(list(filter(lambda c: isinstance(d, c), [int, A, C])))
