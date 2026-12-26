# snakehead: dynamic
# Decorators on methods, cls(**d), and the characters of a str unpacked.
import functools


def log(f):
    @functools.wraps(f)
    def w(self, *a, **k):
        print("call", f.__name__, a, k)
        return f(self, *a, **k)

    return w


def times(n):
    def deco(f):
        def w(*a, **k):
            return [f(*a, **k) for i in range(n)]

        return w

    return deco


class M:
    def __init__(self, x=0, **kw):
        self.x = x
        self.kw = kw

    @log
    def go(self, x, y=2):
        "adds"
        return x + y + self.x

    @times(2)
    @log
    def twice(self, x):
        return x * 2

    @log
    def gen(self, n):
        for i in range(n):
            yield i + self.x

    @log
    def __add__(self, o):
        return self.x + o

    @classmethod
    def make(cls, d):
        return cls(**d)

    @classmethod
    def made(cls, *a):
        return cls(*a, z=1)


class N(M):
    @log
    def go(self, x, y=3):
        return ("N", super().go(x, y))

    def twice(self, x):
        return "plain"


def f(o):
    return o.go(1), o.go(1, y=5), o.twice(4), list(o.gen(2)), o + 1


m = M(10)
print(m.go(1), m.go(1, y=5), m.twice(4), list(m.gen(2)), m + 1, M.go.__name__)
print(f(m))
print(f(N(1)))
g = m.go
print(g(7), M.go(m, 8), M.make({"x": 1, "q": 2}).kw, type(N.make({"x": 5})).__name__, N.made(3).x, N.made(3).kw)
a, *b = "abc"
print(a, b)
for i, j in ["ab", "cd"]:
    print(j, i)


def swap(s):
    x, y = s
    return y, x


print(swap("pq"), swap([1, 2]))
try:
    a, b = "abc"
except ValueError as e:
    print(e)
