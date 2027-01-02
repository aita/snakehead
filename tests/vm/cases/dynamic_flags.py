# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Flag and IntFlag in dynamic code (stdlib/_flags.py): the values of their members, combined ones, and the boundaries
import enum
from enum import Flag, IntFlag, auto, STRICT, CONFORM, EJECT, KEEP, FlagBoundary
class S(Flag, boundary=STRICT):
    A = auto()
    B = auto()
    C = 8
    AB = A | B
class K(Flag, boundary=KEEP):
    A = 1
    B = 4
class C(Flag, boundary=CONFORM):
    A = 1
    B = 4
class J(Flag, boundary=enum.EJECT):
    A = 1
    B = 4
class I(IntFlag):
    A = 1
    B = 4
class IS(IntFlag, boundary=STRICT):
    A = 1
    B = 2
def t(f):
    try: r = f(); print(repr(r), str(r))
    except Exception as e: print(type(e).__name__, e)
for cls in (S, K, C, J, I, IS):
    print(cls, cls.__name__, len(cls), list(cls), cls.A.name, cls.A | cls.B)
    for v in (0, 1, 2, 3, 5, 7, 8, 12, 16, 100, -1, -2, -5, -100, "x", 1.5, True):
        t(lambda: cls(v))
    for f in (lambda: ~cls.A, lambda: ~(cls.A | cls.B), lambda: ~cls(0), lambda: cls.A & 1, lambda: cls.A | 2, lambda: 2 | cls.A, lambda: cls.A ^ cls.A,
              lambda: cls.A in cls, lambda: 5 in cls, lambda: 64 in cls, lambda: "x" in cls, lambda: 1 in cls.A, lambda: cls.B in cls.A, lambda: list(cls.A | cls.B), lambda: cls["B"], lambda: cls["Q"],
              lambda: cls.A < cls.B, lambda: cls.A == 1, lambda: cls.A == cls(1), lambda: cls.A is cls(1), lambda: hash(cls.A) == hash(1), lambda: bool(cls(0)), lambda: len(cls.A | cls.B)):
        t(f)
print(S.__members__)
print(FlagBoundary.KEEP, repr(KEEP), KEEP is enum.KEEP, isinstance(S.A, Flag), isinstance(I.A, Flag), isinstance(I.A, int), issubclass(I, int), issubclass(I, IntFlag), issubclass(S, enum.Flag))
x = S.A
x |= S.B
print(x, x is S.AB, x.value)
x &= ~S.A
print(x)
x ^= S.C
print(x, {S.A | S.C: 1}[S.C | S.A], sorted([I.B, I.A]), sum([I.A, I.B]), max(I), I.A + I.B, I.B - 1, 10 // I.B, I.B << 1, f"{I.B:04d} {I.B!r} {I.B}", "%d %s %r" % (I.A, I.A, I.A), hex(I.B), [10, 20, 30][I.A])
def m(p):
    match p:
        case S.A: return "a"
        case S.B: return "b"
        case S.C: return "c"
    return "many"
print(m(S.A), m(S.A | S.C), m(S.B))
class W(Flag):
    B = 4
    A = 1
    Z = 0
    def has(self, o): return o in self
    @property
    def low(self): return self.name.lower()
    def __str__(self): return "W!" + str(self._value_)
print(list(W), W.B | W.A, repr(W.B | W.A), list(W(5)), W.B.has(W.A), W.A.low, W.Z, W(0), bool(W.Z), [n for n in W.__members__])
F = Flag("F", "x y z")
print(list(F), F.x | F.z)
G = enum.IntFlag("G", ["x", "y"])
print(list(G), G.x | G.y | 8)
