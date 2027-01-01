# SPDX-License-Identifier: MIT
# snakehead: mode=python
import operator
from operator import __add__, __and__ as an
class C:
    def _g(self): return self._x
    def _s(self, v): self._x = v
    x = property(_g, _s)
    y = property(lambda self: self._x * 2, doc="twice")
    z = property(fget=lambda s: s.y, fset=lambda s, v: s._s(v + 1))
    def f(self, a=...): return a is ..., a
    __hash__ = None

    def __eq__(self, other): return self is other
    def n(self): return __class__.__name__, [__class__ for _ in "a"]
class D(C):
    def _g(self): return "no"
    def g(self): return __class__()._g()
c = C(); c.x = 3; print(c.x, c.y, c.z); c.z = 7; print(c.x, C().f(), C().f(1), D().g(), D().n())
d = D(); d.x = 1; print(d.x)
try: c.y = 3
except AttributeError as e: print(e)
try: hash(c)
except TypeError as e: print(e)
print(..., Ellipsis is ..., [...], bool(...), type(...), type(...).__name__, {"a": ...}, ... == 1)
def stub(): ...
print(stub())
def opt(x=..., *y):
    if x is ...: return "none"
    return x
print(opt(), opt(None), opt(1, ...))
print(operator.__lt__(1, 2), __add__(1, 2), an(6, 3), operator.__not__(3))
class S:
    def __getitem__(self, i): return i
    def __setitem__(self, i, v): print(i, v)
s = S(); print(s[1:2], s[1, 2:3], s[...], s[..., 1]); s[::2] = 4
