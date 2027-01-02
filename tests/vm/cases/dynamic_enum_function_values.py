# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A function in an Enum's body is a method, as a member() of one is its value
from enum import Enum, member, Flag
import math
def sq(x): return x * x
class F(Enum):
    A = 1
    SQ = sq
    C = member(sq)
    D = math.pi
print(list(F)[0], len(F), F.SQ(3) if hasattr(F, "SQ") else None, F.C.value(4), F.D.value)
