# snakehead: mode=python
class Mix:
    def hello(self): return "hi " + str(self)
class A(Mix, int): pass
class B(Mix, str): pass
a = A(4); b = B("x"); print(a.hello(), b.hello(), a + 1, isinstance(a, Mix), isinstance(a, int), isinstance(b, str), b + "y")
from enum import Enum, IntEnum
class C(str, Enum):
    X = "x"
class D(int, Enum):
    Y = 2
print(C.X == "x", D.Y + 1, C.X.value, isinstance(D.Y, int))
from typing import NamedTuple
from collections import namedtuple
class P(namedtuple("P", "x y")):
    def s(self): return self.x + self.y
print(P(1, 2).s(), P(1, 2) == (1, 2))
class E2(A):
    def __init__(self, v): self.w = v
print(E2(3), E2(3).w, E2(3).hello())
