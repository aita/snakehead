# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A lambda, or a function, given to a class as an attribute is its method: the special ones too."""


class L:
    __eq__ = lambda self, o: True
    __len__ = lambda self: 3
    __str__ = lambda self: "L!"
    __add__ = lambda self, o: ("add", o)
    __getitem__ = lambda self, i: i * 2
    __contains__ = lambda self, x: x == 5
    __call__ = lambda self, x: x + 1
    __bool__ = lambda self: False
    __lt__ = lambda self, o: True
    __iter__ = lambda self: iter([1, 2])
    __hash__ = lambda self: 7


def f(o):
    return (
        o == 1,
        o != 1,
        len(o),
        str(o),
        o + 2,
        o[4],
        5 in o,
        o(1),
        bool(o),
        o < 3,
        list(o),
        hash(o),
    )


for o in [L()]:
    print(f(o))


class R:
    def __radd__(self, o):
        return "radd"

    def __contains__(self, o):
        return True


class Q:
    __radd__ = lambda self, o: "ql"
    __repr__ = lambda self: "Q!"
    __format__ = lambda self, spec: "F" + spec
    __iadd__ = lambda self, o: "i"
    __setitem__ = lambda self, k, v: print("set", k, v)
    __delitem__ = lambda self, k: print("del", k)
    __int__ = lambda self: 9
    __float__ = lambda self: 1.5
    __index__ = lambda self: 2
    __neg__ = lambda self: "neg"
    __abs__ = lambda self: "abs"
    __enter__ = lambda self: "in"
    __reversed__ = lambda self: iter("rev")


def g(q):
    q[1] = 2
    del q[3]
    r = [
        1 + q,
        repr(q),
        f"{q}",
        f"{q:x}",
        int(q),
        float(q),
        [5, 6, 7][q],
        -q,
        abs(q),
        list(reversed(q)),
        [q],
        str(q),
    ]
    q += 1
    r.append(q)
    return r


for q in [Q()]:
    print(g(q))


class P:
    def x(self, a):
        return a

    def y(self):
        return "Py"


class S(P):
    x = lambda self, q: q * 2


def other(self, a):
    return "other", a


class T(P):
    x = other
    y = lambda self: "Ty"


class U(T):
    def x(self, a):
        return "U", a


class V(P):
    x = None


for s in [S(), P(), T(), U()]:
    print(s.x(1), s.y())


def k(o):
    return o.x(3), hasattr(o, "x"), callable(o.x)


print(k(S()), k(T()))
try:
    k(V())
except TypeError as e:
    print(e)
