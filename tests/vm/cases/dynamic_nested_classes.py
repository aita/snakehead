# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Classes defined inside classes in dynamic code: also read from an Any (k.B), by getattr(), and overridden in a subclass."""
from enum import Enum
class A:
    x = 5
    class B:
        k = 7
        def __init__(self, n):
            self.n = n
        def twice(self):
            return self.n * 2
    class E(Enum):
        ONE = 1
        TWO = "t"
    class Err(Exception):
        pass
    def make(self, n):
        return self.B(n)
    @classmethod
    def other(cls):
        return cls.B(8).twice()
class D(A):
    pass
def g(k):
    return k.B(5).n
print(A.B(2).n, A().make(3).twice(), isinstance(A.B(1), A.B), A.other(), A.B.k)
print(A.E.ONE, repr(A.E.TWO), A.E("t"), [m for m in A.E], A.E)
print(D.B(4).n, A.B, D().make(1).n)
try:
    raise A.Err("x")
except A.Err as e:
    print(repr(e), type(e))
try:
    A.B(1).zz
except AttributeError as e:
    print(e)
print(g(A), g(A()), g(D), hasattr(D, "B"), getattr(A, "B")(3).n)
class F(A):
    class B(A.B):
        def twice(self):
            return -1
print(F().make(1).twice(), F.other(), A().make(1).twice(), F.B)
