# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A diamond's classes in a list, singledispatch, match and copy."""
from functools import singledispatch
import copy, pickle
class A:
    tag = "a"
    def who(self): return type(self).tag
class B(A):
    pass
class C(A):
    tag = "c"
    def cc(self): return super().who() + "!"
class D(B, C):
    def cc(self): return "D" + super().cc()
kinds = [A, B, C, D]
for x in [A(), B(), C(), D()]:
    print([isinstance(x, k) for k in kinds], [issubclass(type(x), k) for k in kinds], x.who())
for x in kinds: print([issubclass(x, y) for y in kinds])
A.tag = "z"; print([x().who() for x in kinds])
B.tag = "b"; print([x().who() for x in kinds])
@singledispatch
def f(x): return "obj"
@f.register(B)
def _(x): return "B"
print(f(D()), f(B()), f(C()), f(1))
def handler(x):
    match x:
        case B(): return "is B"
        case C(): return "is C"
        case _: return "no"
print([handler(k()) for k in kinds])
print(copy.copy(D()).cc(), copy.deepcopy(D()).who())
def check(x, *types): return isinstance(x, types)
print(check(D(), int, B), check(D(), int, str))
