# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Objects that reach a library's code inside a container, whose operators' methods it calls with operands that the program's own
# operators never have (docs/design/flow-types.md, 3).
import functools
import itertools
import math
import operator


class V:
    def __init__(self, x):
        self.x = x

    def __add__(self, o):
        return V(self.x + o)


class S:
    def __init__(self, x):
        self.x = x

    def __add__(self, o):
        return S(self.x + (o if isinstance(o, int) else len(o)))


class N:
    def __init__(self, x):
        self.x = x

    def __sub__(self, o):
        return N([self.x, o])


class R:
    def __init__(self, x):
        self.x = x

    def __rmul__(self, o):
        return R((o, self.x))

    def __mul__(self, o):
        return R((self.x, o))


class T:
    def __init__(self, x):
        self.x = x

    def __add__(self, o):
        return T(self.x + o)


class D:
    def __init__(self, x):
        self.x = x

    def __add__(self, o):
        return D(self.x + o)


class L:
    def __init__(self, x):
        self.x = x

    def __add__(self, o):
        return L(self.x + o)


class A:
    def __init__(self, x):
        self.x = x

    def __add__(self, o):
        return A(self.x + o)


class Box:
    def __init__(self, xs):
        self.xs = xs


def show(x):
    print(repr(x), type(x).__name__)


show((V(1) + 2.5).x)
show(functools.reduce(operator.add, [V(1), 2]).x)
show((S(1) + 2).x)
show(functools.reduce(operator.add, [S(1), "abc", "de"]).x)
show((N(1) - 2).x)
show([q.x for q in itertools.starmap(operator.sub, [(N(1), "a")])])
show((2 * R(1)).x)
show((R(1) * 2).x)
show(math.prod([R(4)], start=2.5).x)
show((T(1) + 2.5).x)
show(functools.reduce(operator.add, (T(1), 2)).x)
show((D(1) + 2.5).x)
held = {"k": [D(1), 2]}
show(functools.reduce(operator.add, held["k"]).x)
show((L(1) + 2.5).x)
box = Box([L(1)])
box.xs.append(2)
show(functools.reduce(operator.add, box.xs).x)
show((A(1) + 2.5).x)
mixed = [A(1), 2]
mixed = mixed if len(mixed) > 1 else 3
show([getattr(q, "x", q) for q in itertools.accumulate(mixed, operator.add)])


# An object that a del's key or an exception's args give on
class Kept:
    def __init__(self, x):
        self.x = x

    def __add__(self, o):
        return Kept(self.x + o)


class Dropper:
    def __delitem__(self, k):
        print(operator.add(k, 2).x)


class Own(Exception):
    def __init__(self, v):
        self.n = 1


print((Kept(1) + 2.5).x)
d = Dropper()
del d[Kept(4)]
try:
    raise Own(Kept(5))
except Own as e:
    print(e.n, operator.add(e.args[0], 2).x)
