# snakehead: mode=python
class I(int): pass
class J(I):
    def twice(self): return self * 2
    def __repr__(self): return f"J({int(self)})"
a, b = I(5), J("7")
print(a, repr(a), b, repr(b), str(b), [a, b], f"{a:03d} {b!r} {b}", "%d %s %r" % (a, b, b), "{:>4}|{}".format(a, b))
print(a + 1, 1 + a, a + b, type(a + b), a * 2, a - 1.5, 10 // a, 10 % a, 2 ** a, -a, abs(I(-3)), ~a, a / 2, divmod(a, 3), divmod(17, a), a << 1, a & 4, 1 | a, a ^ 1)
print(a == 5, 5 == a, a != 5, a < 6, 6 > a, a == 5.0, a == "5", a in (5, 6), [1, 5].index(a), {5: "x"}[a], hash(a) == hash(5), a in {5})
print(isinstance(a, int), isinstance(b, I), isinstance(a, (str, int)), isinstance(a, float), issubclass(J, int), type(a) is int, type(a), type(b).__name__)
print(b.twice(), type(b.twice()), int(b), type(int(b)), float(b), bool(I()), bool(a), I(), I(3.9), I("ff", 16), complex(a))
print(range(a), list(range(I(3))), "abc"[I(1)], [1, 2, 3][I(0):I(2)], "ab" * I(2), [0] * I(2), I(2) * "xy", max(a, b), min(3, a), sum([a, b]), sorted([b, a, 6]))
print(a.bit_length(), a.real, a.imag, a.numerator, a.to_bytes(2, "big"), I.from_bytes(b"\x01\x02", "big"), type(I.from_bytes(b"\x01", "big")).__name__, round(a), round(a, 1), a.conjugate())
import math
print(math.sqrt(I(16)), math.gcd(I(12), 18), math.floor(a), hex(a), bin(a), chr(I(65)), pow(a, 2), pow(a, 2, 3), math.factorial(I(4)))
c = a; c += 1; print(c, type(c), a)
class Meters(int):
    unit = "m"
    def __new__(cls, value, note="none"):
        obj = super().__new__(cls, value)
        obj.note = note
        return obj
    def __add__(self, other):
        return Meters(int(self) + int(other), "sum")
    def __str__(self): return f"{int(self)}{self.unit}"
m = Meters(3, "hi"); n = m + Meters(4)
print(m, m.note, n, n.note, type(n).__name__, repr(n), m.unit, n * 2, sum([m, n]), f"{m}", format(m, "d"), "%s" % m)
class Pos(int):
    def __new__(cls, v):
        if v < 0: raise ValueError("neg")
        return int.__new__(cls, v)
    def __init__(self, v): self.doubled = v * 2
class Pos2(Pos):
    def __new__(cls, v): return super().__new__(cls, v + 1)
print(Pos(3), Pos(3).doubled, Pos2(3), Pos2(3).doubled, isinstance(Pos2(3), Pos))
try: Pos(-1)
except ValueError as e: print(e)
class H(int):
    def __eq__(self, o): return False
    def __hash__(self): return 1
    def __bool__(self): return True
print(H(0) == 0, 0 == H(0), hash(H(5)), bool(H(0)), 1 if H(0) else 2)
def kind(x):
    if isinstance(x, bool): return "bool"
    if isinstance(x, int): return "int" + getattr(x, "unit", "")
    if isinstance(x, str): return "str"
    return "other"
print([kind(x) for x in (1, True, a, m, "s", 1.5)])
for bad in (lambda: I("x"), lambda: a + "s", lambda: a < "s", lambda: a.nothing, lambda: a @ 1):
    try: bad()
    except Exception as e: print(type(e).__name__, e)
a2 = I(5); a2.tag = 9; print(a2.tag, a2)
import json
print(json.dumps([a, {"k": b}]), int.__add__(a, 1), int.__repr__(b))
print({I(1): "a", 1: "b"}, {1, I(1)}, a is a, I(1) is I(1))
