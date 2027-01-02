# snakehead: mode=python
"""Default values, other names of special methods, field(), and hooks that give attributes, in classes of functions."""
from collections import Counter, deque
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


class NoHash:
    __hash__ = None


class Equal:
    def __eq__(self, other):
        return True


class Below(list):
    pass


@dataclass
class Plain:
    a: int = 1


@dataclass(frozen=True)
class Frozen:
    a: int = 1


def value_0():
    @dataclass
    class R:
        a: object = NoHash()
    return R().a is R().a


def value_1():
    @dataclass
    class R:
        a: object = field(default=Equal())
    return R().a is R().a


def value_2():
    @dataclass
    class R:
        a: object = [1][:]
    return R().a is R().a


def value_3():
    @dataclass
    class R:
        a: object = field(default=set([1]))
    return R().a is R().a


def value_4():
    @dataclass
    class R:
        a: object = bytearray(b"a")
    return R().a is R().a


def value_5():
    @dataclass
    class R:
        a: object = field(default=Plain())
    return R().a is R().a


def value_6():
    @dataclass
    class R:
        a: object = deque()
    return R().a is R().a


def value_7():
    @dataclass
    class R:
        a: object = field(default=Counter())
    return R().a is R().a


def value_8():
    @dataclass
    class R:
        a: object = Below()
    return R().a is R().a


def value_9():
    @dataclass
    class R:
        a: object = field(default=(1, []))
    return R().a is R().a


def value_10():
    @dataclass
    class R:
        a: object = NoHash
    return R().a is R().a


def value_11():
    @dataclass
    class R:
        a: object = field(default=Frozen())
    return R().a is R().a


def value_12():
    @dataclass
    class R:
        a: object = range(2)
    return R().a is R().a


def value_13():
    @dataclass
    class R:
        a: object = field(default=frozenset())
    return R().a is R().a


def tried(f):
    try:
        return f()
    except ValueError as e:
        return str(e)
for f in [value_0, value_1, value_2, value_3, value_4, value_5, value_6, value_7, value_8, value_9, value_10, value_11, value_12, value_13]:
    print(tried(f))


def order():
    try:
        @dataclass
        class O:
            a: object = NoHash()
            b: object = print("the body goes on")
        print("not here")
    except ValueError as e:
        print(e)
order()


@dataclass
class Fine:
    a: object = NoHash
    b: tuple = (1, len("ab"))
print(Fine().a is Fine().a, Fine().b)
