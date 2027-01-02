# SPDX-License-Identifier: MIT
# snakehead: mode=python
# unique() and verify() of an Enum of dynamic code; reversed(), hasattr() of the class
import enum
from enum import Enum, unique, IntEnum, Flag, auto, verify, UNIQUE, CONTINUOUS, NAMED_FLAGS
@unique
class A(Enum):
    X = 1
    Y = 2
print(list(A))
class B(IntEnum):
    X = 1
    Y = 1
    Z = 1
    W = 4
class F(Flag):
    A = 1
    B = 4
    C = 7
def attempt(f):
    try: print(f())
    except ValueError as e: print(e)
attempt(lambda: unique(B))
attempt(lambda: enum.unique(A))
attempt(lambda: verify(UNIQUE)(B))
attempt(lambda: verify(CONTINUOUS)(B))
attempt(lambda: verify(CONTINUOUS)(F))
attempt(lambda: enum.verify(NAMED_FLAGS)(F))
@verify(UNIQUE, enum.CONTINUOUS)
class G(Flag):
    A = auto()
    B = auto()
from enum import Enum, IntEnum, StrEnum
class C(Enum):
    A = 1
    B = 2
    def __str__(self): return self.name.lower()
    def __format__(self, spec): return "F" + spec
    def __eq__(self, o): return self is o or o == self.value
    def __hash__(self): return hash(self.value)
    def __lt__(self, o): return self.value < o.value
    @property
    def dbl(self): return self.value * 2
    @staticmethod
    def st(): return "st"
    @classmethod
    def first(cls): return next(iter(cls))
    __order__ = "A B"
print(C.A, f"{C.B:x}", C.A == 1, sorted([C.B, C.A]), C.A.dbl, C.st(), C.first(), C.__members__, C.__name__, len(C), C.A.B if False else 1)
print({c.name: c.value for c in C}, C["A"], C(2), C.A in C, 1 in C, reversed(C).__next__(), hasattr(C, "A"), getattr(C, "B"), C.A.__class__, type(C.A))
for bad in (lambda: C(5), lambda: C["Z"], lambda: C.Q):
    try: bad()
    except Exception as e: print(type(e).__name__, e)
class L(IntEnum):
    LOW = 1
    HIGH = 3
print(L.LOW < L.HIGH, L.HIGH + 1, max(L), L(3), int(L.LOW), [L.LOW] == [1], sorted(L, reverse=True), L.LOW.name, "%d" % L.LOW, f"{L.LOW}")
import json; print(json.dumps({"a": L.LOW}))
class W(StrEnum):
    A = "x"
print(W.A, W.A.upper(), W("x"), W.A == "x", {"x": 1}[W.A])
