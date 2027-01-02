# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Functions, stars and assertions in the bodies of several bases; a base deleted after."""
class A:
    vals = []
    for i in range(3): vals.append(lambda i=i: i)
    def g(self): return [f() for f in self.vals]
class B:
    kinds = {}
    kinds["a"] = 1
    a, *b = [1, 2, 3]
    assert a == 1
class D(A, B): pass
d = D(); print(d.g(), d.kinds, d.a, d.b, D.i)
D.a = 5; print(B.a, D.a, d.a)
class E(B, A):
    kinds = dict(B.kinds, z=2)
    kinds.update(q=3)
print(E.kinds, B.kinds)
class P:
    def f(self): return 1
class Q: 
    def g(self): return 2
class PQ(P, Q): pass
del P
d = PQ(); print(d.f(), d.g())
try: P
except NameError as e: print(e)
