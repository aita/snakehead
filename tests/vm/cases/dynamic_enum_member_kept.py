# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Storing over a member of an Enum: the AttributeError, however its members are made.
from enum import Enum, Flag, IntEnum
class Plain(Enum):
    A = 1
    B = A
    C = object()
class Made(Enum):
    X = (1, 2)
    Y = (3, 4)
    def __init__(self, a, b): self.total = a + b
class New(int, Enum):
    def __new__(cls, v, label):
        o = int.__new__(cls, v)
        o._value_ = v
        o.label = label
        return o
    P = 1, "p"
class Bits(Flag):
    R = 1
    W = 2
    RW = R | W
class Num(IntEnum):
    ONE = 1
def put(c, n, v):
    try:
        setattr(c, n, v)
        print("stored", n)
    except AttributeError as e:
        print(e)
for c, n in [(Plain, "A"), (Plain, "B"), (Plain, "C"), (Made, "X"), (Made, "Y"), (New, "P"), (Bits, "R"), (Bits, "RW"), (Num, "ONE")]:
    put(c, n, 5)
    print(getattr(c, n) == 5, type(getattr(c, n)).__name__)
print(Plain.A.value, Made.Y.total, New.P.label, Bits.RW.value)
