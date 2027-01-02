# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The built-in functions and the ways to call, of dynamic code."""
from harness import run


class P:
    def __init__(self, x):
        self.x = x

    def m(self, a):
        return a

    def __getitem__(self, i):
        return i

    def __call__(self, i):
        return i

    def __add__(self, other):
        return self.x

    def __eq__(self, other):
        return self.x == other.x

    def __hash__(self):
        return 1

    def __enter__(self):
        return self

    def __exit__(self, *e):
        return None

    @property
    def pr(self):
        return self.x

    @classmethod
    def cm(cls, a):
        return a

    @staticmethod
    def sm(a):
        return a


class C(P):
    def m(self, a):
        return super().m(a)


class It:
    def __init__(self, n):
        self.n = n

    def __iter__(self):
        return self

    def __next__(self):
        if self.n == 0:
            raise StopIteration
        self.n -= 1
        return self.n


def f(a):
    return a


def f3(a, b, c):
    return a


def fd(a, b=1, c=None):
    return a


def fk(**kw):
    return len(kw)


def fv(*a):
    return len(a)


def gen(n):
    for i in range(n):
        yield i


def safe(i):
    try:
        raise ValueError(i)
    except ValueError:
        return 0


def w(p):
    with p as q:
        return q


def outer(k):
    def inner(a):
        return a + k

    return inner


def wrap(g):
    def inner(*args, **kw):
        return g(*args, **kw)

    return inner


@wrap
def dec(a):
    return a


xs = [3, 1, 2, 5, 4]
t = (3, 1, 2, 5, 4)
t3 = (1, 2, 3)
kw = {"a": 1, "b": 2, "c": 3}
d = {"a": 1, "b": 2}
s = "hello"
p = P(1)
p2 = P(1)
c = C(1)
m = p.m
la = lambda a: a
cl = outer(1)


def b0(n):
    for i in range(n):
        abs(i - 5)
    return 0


def b1(n):
    for i in range(n):
        len(xs)
    return 0


def b2(n):
    for i in range(n):
        min(i, 5)
    return 0


def b3(n):
    for i in range(n):
        max(xs)
    return 0


def b4(n):
    for i in range(n):
        sum(xs)
    return 0


def b5(n):
    for i in range(n):
        sorted(xs)
    return 0


def b6(n):
    for i in range(n):
        isinstance(i, int)
    return 0


def b7(n):
    for i in range(n):
        int("12")
    return 0


def b8(n):
    for i in range(n):
        str(i)
    return 0


def b9(n):
    for i in range(n):
        float(i)
    return 0


def b10(n):
    for i in range(n):
        ord("a")
    return 0


def b11(n):
    for i in range(n):
        chr(97)
    return 0


def b12(n):
    for i in range(n):
        hash(s)
    return 0


def b13(n):
    for i in range(n):
        divmod(i, 7)
    return 0


def b14(n):
    for i in range(n):
        round(2.567, 1)
    return 0


def b15(n):
    for i in range(n):
        pow(3, i, 7)
    return 0


def b16(n):
    for i in range(n):
        any(xs)
    return 0


def b17(n):
    for i in range(n):
        all(xs)
    return 0


def b18(n):
    for i in range(n):
        list(t)
    return 0


def b19(n):
    for i in range(n):
        tuple(xs)
    return 0


def b20(n):
    for i in range(n):
        set(xs)
    return 0


def b21(n):
    for i in range(n):
        dict(d)
    return 0


def b22(n):
    for i in range(n):
        [a for a in enumerate(xs)]
    return 0


def b23(n):
    for i in range(n):
        [a for a in zip(xs, t)]
    return 0


def b24(n):
    for i in range(n):
        [a for a in zip(xs, t, xs)]
    return 0


def b25(n):
    for i in range(n):
        list(map(f, xs))
    return 0


def b26(n):
    for i in range(n):
        list(filter(f, xs))
    return 0


def b27(n):
    for i in range(n):
        list(reversed(xs))
    return 0


def b28(n):
    for i in range(n):
        list(range(5))
    return 0


def b29(n):
    for i in range(n):
        repr(xs)
    return 0


def b30(n):
    for i in range(n):
        hex(i)
    return 0


def b31(n):
    for i in range(n):
        bin(i)
    return 0


def b32(n):
    for i in range(n):
        getattr(p, "x")
    return 0


def b33(n):
    for i in range(n):
        getattr(p, "q", 0)
    return 0


def b34(n):
    for i in range(n):
        hasattr(p, "x")
    return 0


def b35(n):
    for i in range(n):
        setattr(p, "x", i)
    return 0


def b36(n):
    for i in range(n):
        type(i)
    return 0


def b37(n):
    for i in range(n):
        callable(f)
    return 0


def b38(n):
    for i in range(n):
        format(i, "05d")
    return 0


def b39(n):
    for i in range(n):
        next(iter(xs))
    return 0


def b40(n):
    for i in range(n):
        next(iter(()), 0)
    return 0


def b41(n):
    for i in range(n):
        bytes(xs)
    return 0


def b42(n):
    for i in range(n):
        issubclass(P, object)
    return 0


def b43(n):
    for i in range(n):
        id(p)
    return 0


def b44(n):
    for i in range(n):
        bool(xs)
    return 0


def b45(n):
    for i in range(n):
        xs[slice(1, 3)]
    return 0


def b46(n):
    for i in range(n):
        object()
    return 0


def b47(n):
    for i in range(n):
        vars(p)
    return 0


def b48(n):
    for i in range(n):
        frozenset(xs)
    return 0


def b49(n):
    for i in range(n):
        f3(*t3)
    return 0


def b50(n):
    for i in range(n):
        f3(1, c=3, b=2)
    return 0


def b51(n):
    for i in range(n):
        fd(i)
    return 0


def b52(n):
    for i in range(n):
        f3(**kw)
    return 0


def b53(n):
    for i in range(n):
        p.m(i)
    return 0


def b54(n):
    for i in range(n):
        m(i)
    return 0


def b55(n):
    for i in range(n):
        la(i)
    return 0


def b56(n):
    for i in range(n):
        cl(i)
    return 0


def b57(n):
    for i in range(n):
        P(i)
    return 0


def b58(n):
    for i in range(n):
        sum(gen(10))
    return 0


def b59(n):
    for i in range(n):
        sum(It(10))
    return 0


def b60(n):
    for i in range(n):
        "".join(c for c in s)
    return 0


def b61(n):
    for i in range(n):
        {a: a for a in xs}
    return 0


def b62(n):
    for i in range(n):
        safe(i)
    return 0


def b63(n):
    for i in range(n):
        fk(a=1, b=2)
    return 0


def b64(n):
    for i in range(n):
        fv(1, 2, 3)
    return 0


def b65(n):
    for i in range(n):
        p[i]
    return 0


def b66(n):
    for i in range(n):
        p(i)
    return 0


def b67(n):
    for i in range(n):
        p + p
    return 0


def b68(n):
    for i in range(n):
        p == p2
    return 0


def b69(n):
    for i in range(n):
        p.pr
    return 0


def b70(n):
    for i in range(n):
        P.cm(i)
    return 0


def b71(n):
    for i in range(n):
        P.sm(i)
    return 0


def b72(n):
    for i in range(n):
        c.m(i)
    return 0


def b73(n):
    for i in range(n):
        w(p)
    return 0


def b74(n):
    for i in range(n):
        dec(i)
    return 0


run("abs", b0)
run("len(list)", b1)
run("min 2", b2)
run("max list", b3)
run("sum list", b4)
run("sorted 5", b5)
run("isinstance", b6)
run("int(str)", b7)
run("str(int)", b8)
run("float(int)", b9)
run("ord", b10)
run("chr", b11)
run("hash", b12)
run("divmod", b13)
run("round", b14)
run("pow 3", b15)
run("any", b16)
run("all", b17)
run("list(tuple)", b18)
run("tuple(list)", b19)
run("set(list)", b20)
run("dict(d)", b21)
run("enumerate", b22)
run("zip 2", b23)
run("zip 3", b24)
run("map", b25)
run("filter", b26)
run("reversed", b27)
run("range", b28)
run("repr(list)", b29)
run("hex", b30)
run("bin", b31)
run("getattr", b32)
run("getattr default", b33)
run("hasattr", b34)
run("setattr", b35)
run("type", b36)
run("callable", b37)
run("format", b38)
run("iter+next", b39)
run("next default", b40)
run("bytes(list)", b41)
run("issubclass", b42)
run("id", b43)
run("bool", b44)
run("slice", b45)
run("object", b46)
run("vars", b47)
run("frozenset", b48)
run("f(*a)", b49)
run("f(k=v)", b50)
run("f default", b51)
run("f(**d)", b52)
run("method", b53)
run("bound", b54)
run("lambda", b55)
run("closure", b56)
run("new P", b57)
run("generator /item", b58, 10)
run("class __next__", b59, 10)
run("str.join gen", b60)
run("dict comp", b61)
run("try/except", b62)
run("kwargs fn", b63)
run("varargs fn", b64)
run("__getitem__", b65)
run("__call__", b66)
run("__add__", b67)
run("__eq__", b68)
run("property", b69)
run("classmethod", b70)
run("staticmethod", b71)
run("super", b72)
run("with", b73)
run("decorated", b74)
