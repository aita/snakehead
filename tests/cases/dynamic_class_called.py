# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""An object made by calling a class that is a value, whose __init__ makes garbage and collects before it keeps
anything: nothing but the call holds the object until then."""
import copy
import gc
from collections import namedtuple
from dataclasses import dataclass, field, replace


def churn(n):
    t = 0
    for i in range(n):
        t += len([i, str(i)])
    gc.collect()
    return t


class N:
    def __init__(self, n):
        self.n = n

    def m(self):
        if self.n == 0:
            return 1
        x = [N(self.n - 1)][0]
        type(K0)(x)
        type(K0)(x)
        return 1


class K:
    def __init__(self, x):
        if x is not None:
            x.m()
        self.x = x


class Late:
    def __init__(self, x, *more, key=None):
        churn(50)
        self.x = [x, len(more), key]
        churn(50)


class Below(Late):
    def __init__(self, x):
        churn(20)
        super().__init__(x, 1, 2, key="k")
        self.y = str(x)


class Failed(Exception):
    def __init__(self, what):
        churn(20)
        super().__init__(what + "!")
        self.what = what
        churn(20)


@dataclass
class Data:
    a: object
    b: object = field(default_factory=lambda: [churn(20)])

    def __post_init__(self):
        churn(20)
        self.c = [self.a]


Pair = namedtuple("Pair", "a b")


class Copied:
    def __init__(self, x):
        churn(5)
        self.x = [x]

    def __deepcopy__(self, memo):
        churn(5)
        made = type(self)(copy.deepcopy(self.x, memo))
        churn(5)
        return made


# (self is not used once the garbage is made)
class First:
    def __init__(self, x):
        self.x = [x]
        churn(50)


class Bare:
    def __init__(self, x):
        if x is not None:
            churn(x)


class Quiet(Exception):
    def __init__(self, what):
        super().__init__(what + "?")
        churn(20)


class Stored:
    def __init__(self, x):
        self.x = [x]
        churn(5)

    def __copy__(self):
        return type(self)(self.x)

    def __deepcopy__(self, memo):
        return type(self)(copy.deepcopy(self.x, memo))


K0 = K(None)


def main():
    print(type(K0)([N(9)][0]).x.n)
    for make in [Late, Below, Copied, First, Stored]:
        made = make(7)
        churn(20)
        print(type(made).__name__, made.x)
    late = [Late][0](1, 2, 3, key=[4])
    print(late.x)
    try:
        raise [Failed][0]("no")
    except Failed as e:
        print(e, e.what, e.args)
    bare = [Bare][0](30)
    other = [str(i) for i in range(200)]
    print(type(bare).__name__, len(other), isinstance(bare, Bare))
    try:
        raise [Quiet][0]("no")
    except Quiet as e:
        print(e, e.args)
    s = Stored("s")
    print(copy.copy(s).x, copy.deepcopy(s).x, copy.copy([Stored][0](1)).x)
    pair = [Pair][0]([1], str(2))
    churn(20)
    print(pair, pair._replace(b=[3]))
    d = Data("d")
    print(replace(Data("d"), a=["e"]).c, copy.copy(d).b, copy.deepcopy(d).c)
    print(copy.deepcopy(Copied("z")).x)


main()
