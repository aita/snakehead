# snakehead: mode=python
import math
class F(float): pass
class Celsius(float):
    def __new__(cls, v, unit="C"):
        o = float.__new__(cls, v); o.unit = unit; return o
    def __str__(self): return f"{float(self):.1f}{self.unit}"
    def __add__(self, o): return Celsius(float.__add__(self, o), self.unit)
f, c = F(2.5), Celsius("36.6")
print(f, repr(f), c, repr(c), [f, c], f"{f:.3f} {c}", "%.2f %s" % (f, c), c + 1, type(c + 1).__name__, f + 1, 1 + f, f * 2, 2 / f, f // 2, f % 2, f ** 2, -f, abs(F(-1)), divmod(f, 2), round(f), round(F(2.567), 2))
print(f == 2.5, 2.5 == f, f < 3, 3 > f, f != 2.5, hash(f) == hash(2.5), {2.5: 1}[f], isinstance(f, float), isinstance(f, int), type(f) is float, issubclass(Celsius, float), int(f), float(f), type(float(f)), bool(F()), f.is_integer(), f.as_integer_ratio(), 1)
print(math.sqrt(F(16)), math.floor(f), math.ceil(f), math.isnan(F("nan")), sum([f, c]), max(f, 1), min(f, c), sorted([c, f, 3.0]), F("inf"), f.real, f.imag)
import json; print(json.dumps([f, c]))
class B(bytes): pass
b = B(b"abc"); print(b, repr(b), b + b"d", b"z" + b, b[0], b[1:], len(b), b == b"abc", b"abc" == b, {b"abc": 1}[b], b.decode(), b.upper(), b.hex(), list(b), 97 in b, b"b" in b, isinstance(b, bytes), B([1, 2]), B(3), type(B.fromhex("ff")).__name__, b.split(b"b"), b * 2, bytes(b), type(bytes(b)), b"-".join([b, b]), hash(b) == hash(b"abc"), B("é", "utf8"))
class T(tuple): pass
class Pt(tuple):
    def __new__(cls, x, y): return tuple.__new__(cls, (x, y))
    x = property(lambda self: self[0])
    y = property(lambda self: self[1])
    def __add__(self, o): return Pt(self.x + o[0], self.y + o[1])
t, p = T([1, 2]), Pt(3, 4)
print(t, repr(p), p.x, p.y, p + (1, 1), type(p + p).__name__, t + (3,), (0,) + t, type(t + t), t * 2, 2 * t, t[0], t[-1], t[0:1], len(t), 2 in t, list(t), t == (1, 2), (1, 2) == t, t < (1, 3), (1, 1) < t, hash(t) == hash((1, 2)), {(1, 2): "k"}[t], isinstance(t, tuple), type(t) is tuple, t.index(2), t.count(1), T(), T("ab"), bool(T()), tuple(t), type(tuple(p)))
x, y = p; print(x, y, [*t], max(t), sum(t), sorted(p, reverse=True), "%d-%d" % p, "{}/{}".format(*p)); a, *r = T("abc"); print(a, r)
def fn(*a): return a
print(fn(*p), isinstance(p, (list, tuple)), dict([p]), [i for i in p], zip(t, p).__next__(), p in [(3, 4)], (3, 4) in {p})
for bad in (lambda: t + [1], lambda: t < 1, lambda: t[5], lambda: f + "a", lambda: b + "a", lambda: T(1), lambda: F("z")):
    try: bad()
    except Exception as e: print(type(e).__name__, e)
def kind(x):
    if isinstance(x, tuple): return "tuple%d" % len(x)
    if isinstance(x, (float, bytes)): return "fb"
    return "?"
print([kind(x) for x in (t, p, (1,), f, 1.0, b, 1)])
match p:
    case (3, z): print("seq", z)
class Fz(frozenset):
    def __new__(cls, *xs): o = super().__new__(cls, xs); o.n = len(xs); return o
z = Fz(1, 2, 2); print(z, z.n, z | {3}, z == {1, 2})
