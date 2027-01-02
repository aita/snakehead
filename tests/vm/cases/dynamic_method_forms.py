# SPDX-License-Identifier: MIT
# snakehead: mode=python
# functools.singledispatchmethod and partialmethod
import functools
from functools import singledispatchmethod, partialmethod
class M:
    @functools.singledispatchmethod
    def show(self, x, *, k=0): return ("obj", k)
    @show.register
    def _(self, x: int, *, k=0): return ("int", k)
    @show.register(str)
    def _(self, x, k=0): return ("str", x)
    @show.register(list)
    @show.register(tuple)
    def _seq(self, x): return "seq"
    @singledispatchmethod
    @classmethod
    def make(cls, x): return (cls.__name__, "any")
    @make.register
    @classmethod
    def _(cls, x: float): return (cls.__name__, "float")
    def base(self, a, b, k=1): return (a, b, k)
    ten = functools.partialmethod(base, 10)
    kw = partialmethod(base, 1, k=5)
class N(M): pass
m = M()
print(m.show(1), m.show("a"), m.show(1.5, k=2), m.show(True), M.make(1), N.make(1.5), N().show(3))
print(m.ten(2), m.kw(3), m.kw(3, k=7), m.ten(b=4), N().ten(1))
try: m.show()
except TypeError as e: print(e)
