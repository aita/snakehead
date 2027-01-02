# snakehead: mode=python
"""Enums, NamedTuples, Protocols, dataclasses and decorated classes in functions."""
import enum
from enum import Enum, IntEnum, auto
from typing import NamedTuple, Protocol, runtime_checkable
def f():
    class Color(Enum):
        RED = 1
        GREEN = auto()
        BLUE = RED
        def low(self): return self.name.lower()
    class N(IntEnum):
        A = 1
        B = A + 1
    return [c for c in Color], Color.RED.low(), Color(2), N.B + 1, Color.BLUE is Color.RED, Color.__qualname__, repr(N.A)
print(f(), f())
def g():
    class P(NamedTuple):
        x: int
        y: int = 2
    @runtime_checkable
    class HasX(Protocol):
        x: int
    p = P(1)
    return p, p.y, p._replace(x=4), isinstance(p, HasX), isinstance(3, HasX)
print(g())
def h(k):
    class E(enum.Enum):
        A = "a"
        def plus(self): return self.value + k
    return E.A.plus()
print(h("z"))

from functools import total_ordering
from dataclasses import dataclass, field
def f(k):
    @total_ordering
    class A:
        def __init__(self, v): self.v = v
        def __eq__(self, o): return self.v == o.v
        def __lt__(self, o): return self.v + k < o.v
    return A(1) < A(3), A(1) >= A(3), A(1) <= A(1)
print(f(1))
def g(k):
    @dataclass
    class P:
        x: int
        y: list = field(default_factory=lambda: [k])
        def s(self): return self.x + k
    return P(1), P(2).s()
print(g(7))
def h():
    class A:
        def _get(self): return 5
        x = property(_get)
        f = lambda self: 6
        @staticmethod
        def s(): return 7
        t = 5
    a = A()
    return a.x, 1, a.f(), a.s(), a.t
print(h(), h())
def unbound():
    class A:
        def m(self): return zz
    try: A().m()
    except NameError as e: print(type(e).__name__, e)
    zz = 1
    return A().m()
print(unbound())
def early():
    try:
        C()
    except UnboundLocalError as e: print(type(e).__name__, e)
    class C: pass
    return C().__class__.__name__
print(early())
def cond(a):
    if a: x = 1
    class C:
        def m(self): return x
    try: return C().m()
    except NameError as e: return str(e)
print(cond(0))
