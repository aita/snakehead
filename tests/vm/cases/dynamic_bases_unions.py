# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""isinstance() with a union that has one of several bases in it."""
class A:
    n = 1
class C: pass
class D(A, C): pass
T = A | int
def q(x, t): return isinstance(x, t)
print(q(D(), T), q(C(), T), q(D(), A | None), q(None, A | None), issubclass(D, A | int), q(D(), (str, T)))
def r(x): return isinstance(x, A | C), isinstance(x, int | str | A), isinstance(x, (int, C | A))
print(r(D()), r(A()), r(C()), r(1))
def s(x): return isinstance(x, T), isinstance(x, A | None)
print(s(D()), s(1), s(None))
