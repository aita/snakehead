# snakehead: dynamic
"""Default values, other names of special methods, field(), and hooks that give attributes, in classes of functions."""
from dataclasses import dataclass, field

DEFAULT = 7


def late(n):
    out = []
    for i in range(3):
        class C:
            def m(self, i=i, k=DEFAULT, *, j=n, z=[]):
                "doc"
                z.append(i)
                return i, k, j, len(z), n
        c = C()
        out.append((c.m(), c.m(5, j=0), C.m.__doc__))
    return out
print(late("a"))
print(late("b"))


def add(n):
    class V:
        size = 3
        def __init__(self, v: int = DEFAULT + 1, w=None):
            self.v = v
            self.w = w
        def __add__(self, o):
            return V(self.v + n)
        __radd__ = __add__
        def __eq__(self, o):
            return self.v == o.v
        def __repr__(self):
            return f"V({self.v})"
        __str__ = __repr__
    return V() + 1, 1 + V(2), str(V(9)), V(1) == V(1), V().v
print(add(1), add(2))


def own():
    class C:
        xs = [1, 2]
        def m(self, ys=xs, n=len(xs)):
            return ys is self.xs, n
    return C().m(), C().m([1])
print(own())


def data(n):
    @dataclass
    class D:
        a: int = field(default=n)
        b: object = field(default=n * 2, compare=False)
        c: list = field(default_factory=list)
        d: int = n + 1
    return D(), D(1, 2), D() == D(), D().c is D().c
print(data(4))


class Base:
    def __init_subclass__(cls, tag=None, **kw):
        super().__init_subclass__(**kw)
        cls.tag = tag
        setattr(cls, "low", cls.__name__.lower())


def hooked(n):
    class Sub(Base, tag=n):
        def get(self):
            return self.tag, self.low, n
    class Below(Sub):
        pass
    return Sub().get(), Sub.tag, Below().get(), Below.tag
print(hooked("x"))
def first(n):
    class C:
        def __init__(self, a=n): self.a = a
    return C().a, C(3).a
print(first(1), first(2), first([])[0])
def second(n):
    class C:
        def m(self, a=n): return a
    return C
print(second(1)().m(), second(1)().m())
