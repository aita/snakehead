# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Enum members set again, __missing__ and __setitem__ of the collections' subclasses, defaults of
functions of one name, and operator.abs"""
from enum import Enum
from collections import Counter, OrderedDict, defaultdict, namedtuple
import operator
def t(f):
    try: print(f())
    except Exception as e: print(type(e).__name__, e)
class C(Enum):
    RED = 1
    _hid = 2
    BLUE = 3
def reb():
    C.RED = 5
t(reb); print(C.RED, list(C), C["_hid"])
class D(defaultdict):
    def __missing__(self, k): return "m" + str(k)
d = D(int)
t(lambda: d["q"]); print(dict(d), D(int, a=1))
class O(OrderedDict):
    def __setitem__(self, k, v): super().__setitem__(k, v * 2)
o = O(a=1)
o.update(b=2)
o.update({"c": 3})
print(o, O([("z", 1)]))
def h(x=[1]):
    def h(x=[9]): return x
    return x, h()
t(h)
class A_f:
    def g(self, x=[1]): return x
def A_f_g(x=[2]): return x
t(lambda: (A_f().g(), A_f_g()))
print(Counter({"a": 1.5, "b": "x"}))
class V:
    def __abs__(self): return "abs"
t(lambda: operator.abs(V())); t(lambda: (operator.abs(True), operator.abs(-0.0), operator.neg(True), operator.pos(True)))
