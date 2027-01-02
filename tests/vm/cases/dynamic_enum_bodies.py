# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What stands in an Enum's body beside its members, and Enums of strs and ints (Dynamic.enum_class)
import enum
from enum import Enum, IntEnum, StrEnum, auto, nonmember, member
def t(f):
    try: r = f(); print(repr(r), str(r))
    except Exception as e: print(type(e).__name__, e)
class A(Enum):
    _ignore_ = ["tmp", "k"]
    tmp = 5
    X = tmp + 1
    k = [1, 2]
    Y = len(k)
    _hidden = 3
    Z = _hidden * 2
    __private = 4
    P = nonmember({"a": 1})
    L = lambda self: 5
    M, N = range(10, 12)
    allm = nonmember((X, Y))
print(list(A), A.P, A._hidden, A.allm, A.X.L())
t(lambda: A.tmp)
t(lambda: A("q"))
class Mid(str, Enum):
    pass
class D(Mid):
    A = auto()
    B = "b"
    C = 3
print(list(D), D.C == "3", D("3"), D.A, f"{D.B}")
class T(str, Enum):
    A = auto()
    B = auto()
print(list(T))
class N(int, Enum):
    A = "5"
    C = True
print(list(N), N.A + 1)
class IE(IntEnum):
    B = 1.5
    C = 7
    D = auto()
print(list(IE), IE(1))
class Bad:
    pass
class G(StrEnum):
    def _generate_next_value_(name, start, count, last_values):
        return name.replace("_", "-")
    A_B = auto()
    C = auto()
print(list(G), G("A-B"))
from enum import Enum, auto
class Named(Enum):
    def _generate_next_value_(name, start, count, last_values): return name.title()
class Titled(Named):
    X = auto()
    YY = auto()
class Next(Enum):
    @staticmethod
    def _generate_next_value_(name, start, count, last_values): return (name, start, count, last_values)
    P = auto()
    Q = 5
    R = auto()
print(list(Titled), list(Next), Titled("Yy"))
from enum import Enum
class Missing(Enum):
    A = 1
    B = 2
    @classmethod
    def _missing_(cls, value):
        if value == "a": return cls.A
        if value == 9: return "bad"
        if value == 8: raise KeyError("k")
        return None
print(Missing("a"), Missing(2))
for v in (7, 9, 8):
    try: Missing(v)
    except Exception as e: print(type(e).__name__, e, repr(e.__context__))
v = Missing; print(v("a"))
from enum import Enum, IntEnum, auto
class Mix:
    def show(self): return f"<{self.name}={self.value}>"
class Mixed(Mix, Enum):
    A = 1
print(Mixed.A.show(), isinstance(Mixed.A, Mix))
