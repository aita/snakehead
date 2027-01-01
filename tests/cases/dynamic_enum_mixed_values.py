# snakehead: mode=python
# class S(str, Enum) and class N(int, Enum): the values are what str() and int() make of those written, auto() too.
import enum
from enum import Enum, auto
class S(str, Enum):
    A = auto()
    B = 1
    C = "c"
class N(int, Enum):
    A = 7
    B = auto()
    C = "3"
    D = 2.5
    E = True
print(repr(S.A.value), repr(S.B.value), S.C, S.A == "1", len(S.B), repr(S.A), S("1"))
print(repr(N.A.value), repr(N.B.value), N.A + 1, repr(N.C), N.C + 1, repr(N.D), N(8), len(N), N.E.name)
def loud(f):
    def g(self): return f(self).upper()
    return g
K = "k"
class T(str, enum.Enum):
    LOW = K
    NEG = -3
    P = f"x{K}"
    Q = enum.auto() if False else "q"
    @loud
    def text(self): return self.value + "!"
print([m.value for m in T], T.LOW.text(), T("-3").name, T.P == "xk", T.NEG.startswith("-"))
class A2(int, enum.Enum):
    X = enum.auto(); Y = enum.auto(); Z = 10; W = enum.auto()
print([m.value for m in A2], A2.W > A2.Z)
