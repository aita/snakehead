# SPDX-License-Identifier: MIT
# snakehead: mode=python
import functools
def deco(f):
    @functools.wraps(f)
    def w(*a, **k):
        print("call", f.__name__, a, k)
        return f(*a, **k)
    return w
def tag(n):
    def d(f): return lambda *a, **k: (n, f(*a, **k))
    return d
class C:
    base = 10
    @staticmethod
    @deco
    def s(x, y=2): return x + y
    @classmethod
    @tag("t")
    @deco
    def c(cls, *a, **k): return cls.__name__, cls.base, a, k
class D(C):
    base = 20
print(C.s(1), C().s(1, y=5), C.c(1, z=2), D.c(), D().c(3))
