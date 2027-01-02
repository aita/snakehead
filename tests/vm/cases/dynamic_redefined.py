# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Functions and classes defined more than once: the name is what was defined last when it is read."""


def f():
    return 1


g = f


def f(x):
    return 2 + x


print(f(1), g(), f.__name__)


def user():
    return f(3)


print(user())


def f(*a, **k):
    return a, k


print(user(), f(1, z=2))
if user():
    def f(x=5, *, y=6):
        return x, y
else:
    def f():
        return None
print(f(), f(y=1))


def inner():
    def k():
        return 1
    a = k

    def k(x):
        return x
    return a() + k(2)


print(inner())


def gen():
    yield 1


print(list(gen()))


def gen():
    yield 2


print(list(gen()))
from dataclasses import dataclass
class A: pass
class A:
    def f(self): return self.zz
    @property
    def p(self): return 1
print(A.__name__, A.__qualname__, A, type(A()).__name__, repr(A()).split(" at ")[0], A().f.__name__)
try: A().f()
except AttributeError as e: print(e)
try: A(1)
except TypeError as e: print(e)
try: A().f(1)
except TypeError as e: print(e)
try: A().p = 3
except AttributeError as e: print(e)
@dataclass
class P:
    x: int
print(P(1))
@dataclass
class P:
    x: int
    y: int = 2
print(P(1), P(1) == P(1, 2))
class E(Exception): pass
class E(E):
    def __str__(self): return "s"
print(repr(E(1)), E.__name__)
class S:
    def g(self): return "S1"
class S(S):
    def g(self): return super().g() + "S2"
print(S().g())
def h(a, b): return a
def h(a): return a
try: h(1, 2)
except TypeError as e: print(e)
try: h()
except TypeError as e: print(e)
from enum import Enum
class C(Enum):
    A = 1
class C(Enum):
    A = 2
    B = 3
print(C.A, C.B, list(C), C(3))


class A:
    x = 1

    def m(self):
        return 1

    def m(self):
        return 2


a = A()


class A:
    x = 2


print(a.x, a.m(), A().x, isinstance(a, A), type(a) is A, type(A()) is A)
