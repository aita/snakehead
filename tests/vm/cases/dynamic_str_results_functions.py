# SPDX-License-Identifier: MIT
# snakehead: mode=python
# str() and repr() that give an object of a class below str, in functions whose types are inferred and into fields and lists with hints


class T(str):
    def hi(self):
        return "hi " + self


class A:
    def __init__(self, n):
        self.n = n

    def __str__(self):
        return T(self.n)

    def __repr__(self):
        return T("r" + self.n)


class Five:
    def __str__(self):
        return 5


def g(x):
    return str(x)


def h(x, y):
    a = repr(x)
    b = str(y)
    return a, b, len(a) + y


def k(n: int) -> str:
    return str(n) + str(A("z"))


def nested(x):
    s = str(x)

    def inner():
        return s

    return inner()


class B:
    s: str
    n: int

    def __init__(self, x: A | Five) -> None:
        self.s = str(x)
        self.n = len(self.s)


class C:
    def __init__(self, x):
        self.s = str(x)


def joined(xs: list[A]) -> str:
    ordered = " ".join(map(str, sorted(xs, key=str)))
    return ",".join(str(x) for x in xs) + ordered


s = g(A("a"))
print(type(s).__name__, s.hi())
a, b, c = h(A("b"), 3)
print(type(a).__name__, type(b).__name__, c, a.hi())
print(k(4), type(k(4)).__name__)
print([type(x).__name__ for x in [str(A("q")) for _ in range(2)]], [type(x).__name__ for x in {str(A("q")): 1}])
print(nested(A("n")).hi(), C(A("c")).s.hi(), B(A("bb")).s, B(A("bb")).n)
try:
    B(Five())
except TypeError as e:
    print(e)
print(joined([A("y"), A("x")]))
