# SPDX-License-Identifier: MIT
# snakehead: mode=python
# In dynamic code: a function whose inferred type parameter would be named T where T is something else: a parameter, a local, a class or a
# variable of the module, a name of a function inside it, or a class that only a hint of it names.
from typing import NamedTuple


class T:
    def __init__(self, n: int) -> None:
        self.n = n


class U(NamedTuple):
    n: int


V = 40


def parameter(x, T):
    print(T)
    return [x]


def local(x):
    T = [x]
    T.append(x)
    return T


def of_class(x):
    print(T(3).n)
    return x


def of_hint(x, t):
    print(t.n)
    return x


def of_variable(x, y):
    print(U(V).n)
    return y


def nested(x):
    def add(T: int) -> int:
        return T + 1

    print(add(1), [T for T in [1, 2]])
    return [x]


def looped(x):
    n = 0
    for T in range(3):
        n += T
    print(n)
    return x


class Holder:
    def kept(self, x, T):
        print(T)
        return x

    def made(self, x):
        print(T(V).n)
        return [x]


print(parameter(1, 2), parameter("a", 3))
print(local(1), local("a"))
print(of_class(1), of_class("a"))
print(of_hint(1, T(4)), of_hint("a", T(5)))
print(of_variable(1, 2.5), of_variable("a", "b"))
print(nested(1), nested("a"))
print(looped(1), looped("a"))
h = Holder()
print(h.kept(1, 2), h.kept("a", 2), h.made(1), h.made("b"))
