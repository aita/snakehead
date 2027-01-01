# snakehead: mode=python
# operators and calls of objects whose classes have methods for them: every way an operation ends, at one instruction with classes that change
class V:
    def __init__(self, x):
        self.x = x

    def __add__(self, o):
        if isinstance(o, V):
            return V(self.x + o.x)
        if isinstance(o, int):
            o = V(o)   # (its argument assigned to)
            return self + o
        return NotImplemented

    def __radd__(self, o):
        if isinstance(o, str):
            return NotImplemented
        return V(o * 10 + self.x)

    def __sub__(self, o):
        return self.x - o.x

    def __mul__(self, k):
        return V(self.x * k) if k != 13 else NotImplemented

    __rmul__ = __mul__

    def __truediv__(self, k):
        return self.x / k

    def __pow__(self, k, mod=None):
        return ("pow", self.x, k, mod)

    def __matmul__(self, o):
        self = o   # (and self)
        return self

    def __mod__(self, o):
        yield self.x
        yield o

    def __call__(self, a, b=5):
        return (self.x, a, b)

    def __repr__(self):
        return f"V({self.x})"


class W(V):
    def __radd__(self, o):
        return ("W first", o, self.x)

    def __iadd__(self, o):
        if o == 3:
            return NotImplemented
        self.x += 1
        return self

    def __repr__(self):
        return f"W({self.x})"


class Other:
    def __init__(self):
        self.n = 0

    def __radd__(self, o):
        self.n += 1
        return ("other", self.n)

    def __add__(self, o):
        return NotImplemented

    def __call__(self):
        return self.n

    def __repr__(self):
        return "Other"


class Bad:
    def __add__(self, o):
        raise ValueError(f"no {o}")

    def __iadd__(self, o):
        return 1 // 0

    def __repr__(self):
        return "Bad"


class Deep:
    def __init__(self, n):
        self.n = n

    def __add__(self, o):
        if self.n == 0:
            return o
        return Deep(self.n - 1) + (o + 1)


class Endless:
    def __add__(self, o):
        return self + o


class Vec:
    def __init__(self, x, y):
        self.x = x
        self.y = y

    def __add__(self, o):
        return Vec(self.x + o.x, self.y + o.y)

    def __mul__(self, o):
        return self.x * o.x + self.y * o.y

    def __eq__(self, o):
        return self.x == o.x

    def __floordiv__(self, k) -> int:
        return self.x // k

    def __or__(self, k) -> bool:
        return self.x > k

    def __and__(self, k) -> float:
        return self.x / k

    def __xor__(self, k: int) -> "Vec":
        return Vec(self.x ^ k, 0)


def add(a, b):
    return a + b


def iadd(a, b):
    a += b
    return a


def sub(a, b):
    return a - b


def mul(a, b):
    a = a * b
    return a


def div(a, b):
    return a / b


def power(a, b):
    b = a ** b
    return b


def mat(a, b):
    return a @ b


def mod(a, b):
    return a % b


def floordiv(a, b):
    return a // b


def bits(a, b):
    return (a | b, a & b, a ^ b)


def call(f, *a):
    if len(a) == 0:
        return f()
    if len(a) == 1:
        return f(a[0])
    return f(a[0], a[1])


def named(f, a):
    return f(a, b=7)


def show(r):
    if hasattr(r, "__next__"):
        return list(r)
    return r


def tried(f, *a):
    try:
        r = f(a[0], a[1]) if len(a) == 2 else f(*a)
        return repr(show(r))
    except OverflowError as e:
        return type(e).__name__   # (its text is the C library's)
    except (TypeError, ValueError, ZeroDivisionError, AttributeError) as e:
        return f"{type(e).__name__}: {e}"


def everything():
    things = [V(1), W(2), Other(), Bad(), 3, 2.5, "s", None, [1], (2,), True, V(4), W(5), 13]
    seen = []
    for f in (add, iadd, sub, mul, div, mat, power, mod):
        for a in things:
            for b in things:
                if f is power and (isinstance(a, str) or isinstance(b, str)):
                    continue
                seen.append(tried(f, a, b))
    return seen


def loop(n):
    v = V(0)
    one = V(1)
    t = 0
    for i in range(n):
        v = v + one
        v = v + 2
        w = 5 + v
        t += w.x
        v = v * 1
        t += (2 * v).x
        t += v - one
    return (v, t)


def vectors(n):
    p = Vec(0, 0)
    d = Vec(1, 2)
    t = 0
    for i in range(n):
        p = p + d
        p += d
        t += p * d
    return (p.x, p.y, t, p // 3, p | 5, p & 4, (p ^ 1).x)


def caught(n):
    bad = 0
    b = Bad()
    for i in range(n):
        try:
            b + i
        except ValueError as e:
            bad += len(str(e))
        try:
            b += i
        except ZeroDivisionError:
            bad += 1
    return bad


def powers():
    out = []
    for a in (0.0, -0.0, 1.5, -2.5, 1e200, 4, -4, 0, 2):
        for b in (2, 0.5, -1, 2.0, 3, 0, 1e3, -0.5):
            if isinstance(a, float) or isinstance(b, float):
                if a < 0 and b != int(b):
                    continue
                out.append(tried(power, a, b))
    return out


first = everything()
for x in first:
    print(x)
print(everything() == first or "changed, as objects do")
print(loop(300), vectors(300), caught(200))
for x in powers():
    print(x)
v = V(9)
for k in range(60):
    r = (call(v, 1), call(v, 1, 2), named(v, k), tried(call, Other()), call(W(k), k), tried(call, v), tried(call, 5, 1), call(len, "abc"))
print(r)
print(Deep(40) + 1)
try:
    Endless() + 1
except RecursionError:
    print("RecursionError")


def mixed(fs, n):   # (functions and objects that are called, at one instruction)
    t = 0
    for i in range(n):
        t += fs[i % len(fs)](i)
    return t


class C1:
    def __call__(self, i):
        return i


class C2:
    def __call__(self, i, k=3):
        return k


def f1(i):
    return 1


print(mixed([C1(), f1, C2(), len.__class__ and f1, C1(), lambda i: 2], 300), mixed([f1, C1()], 300), mixed([C2()], 100))
