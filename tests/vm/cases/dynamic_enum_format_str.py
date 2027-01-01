# SPDX-License-Identifier: MIT
# snakehead: mode=python
# format() of an IntEnum, StrEnum or IntFlag member whose class has a __str__
from enum import IntEnum, StrEnum, Enum, IntFlag, Flag
class A(IntEnum):
    a = 1
    def __str__(self): return "s" + self.name
class B(StrEnum):
    a = "x"
    def __str__(self): return "s" + self.name
class C(int, Enum):
    a = 1
    def __str__(self): return "s" + self.name
class D(IntFlag):
    a = 1
    def __str__(self): return "s" + self.name
class E(Enum):
    a = 1
    def __str__(self): return "s" + self.name
for m in A.a, B.a, C.a, D.a, E.a: print(m, format(m), f"{m}", f"{m!s:>5}", "%s" % m, "{}".format(m), repr(m))
print(f"{A.a:3}|{D.a:3}|{B.a:3}|")
