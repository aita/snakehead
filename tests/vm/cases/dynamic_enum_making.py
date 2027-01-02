# SPDX-License-Identifier: MIT
# snakehead: mode=python
# How the members of an Enum of dynamic code are made: __new__, __init__, _generate_next_value_, _missing_, nonmember(), a value that is no literal (stdlib/_enum.py)
from enum import Enum, IntEnum, auto
from collections import namedtuple
P = namedtuple("P", "a b")
vals = [("x", 1), ("y", 2)]
def two(n): return (n, n * 2)
class E(Enum):
    A = two(1)
    B = vals[1]
    C = P(3, 4)
    D = (5,) + (6,)
    def __init__(self, a, b):
        super().__init__()
        self.a = a
        self.b = b
print([(m.a, m.b, m.value) for m in E], E((1, 2)), E.B)
class One(Enum):
    A = two(1)[0]
    B = str(5)
    C = [1, 2]
    def __init__(self, x):
        self.x = x
print([(m, m.x) for m in One])
class New(Enum):
    def __new__(cls, a, b="dflt"):
        o = object.__new__(cls)
        o._value_ = a
        return o
    def __init__(self, a, b="dflt"):
        self.b = b
        self.both = (self._value_, b, self._name_)
    A = 1
    B = 2, "two"
    C = 1, "alias"
print([(m, m.b, m.both) for m in New], New(2), New.C)
class NoVal(Enum):
    def __new__(cls, *args):
        o = object.__new__(cls)
        o.n = len(args)
        return o
    A = 1, 2
    B = "x"
print([(m, m.n) for m in NoVal])
class AutoN(Enum):
    def __new__(cls, *args):
        value = len(cls.__members__) + 1
        obj = object.__new__(cls)
        obj._value_ = value
        return obj
class Colors(AutoN):
    RED = ()
    GREEN = ()
    BLUE = "note"
    def __init__(self, note="none"):
        self.note = note
print([(m, m.note) for m in Colors], Colors(3))
class I(int, Enum):
    def __new__(cls, v, label):
        o = int.__new__(cls, v)
        o._value_ = v
        o.label = label
        return o
    A = 1, "one"
    B = 2, "two"
print(I.A + 1, I.B.label, I(2), [i for i in I], repr(I.A), I.A)
class J(IntEnum):
    def __new__(cls, v, label=""):
        o = int.__new__(cls, v)
        o._value_ = v
        o.label = label
        return o
    A = 1, "one"
    B = 5
print(J.A + 1, J.A.label, J.B, repr(J.B), J.B.label == "")
class Err(Enum):
    def __new__(cls, code):
        o = object.__new__(cls)
        o._value_ = code
        return o
    @classmethod
    def _missing_(cls, v):
        for m in cls:
            if str(m.value) == v: return m
    A = auto()
    B = auto()
print(Err("2"), list(Err))
