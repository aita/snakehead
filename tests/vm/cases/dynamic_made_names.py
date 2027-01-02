# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The variables the compiler makes beside a definition (syntax/made.ml): defaults and class attributes
whose names join alike, a tuple as a default, NotImplemented given as an argument; the collections'
subclasses, copied; a match over an Enum with aliases."""
def f(x=[1]): return x
g = f
print(g() is f())
def w1():
    def f_a(b=[1]): return b
    def f(a_b=[2]): return a_b
    return f_a(), f(), f_a() is f_a()
print(w1())
from collections import Counter, OrderedDict
class MC(Counter):
    def __missing__(self, k): return -1
class O(OrderedDict):
    def __setitem__(self, k, v): super().__setitem__(k, v * 2)
o = O(a=1)
print(MC()["q"], MC("aab").copy(), Counter("ab")["z"], o.copy(), o | {"k": 1}, o.setdefault("b", 3), o)
from enum import Enum
class E(Enum):
    A = 1
    B = 2
    A2 = 1
    A3 = A
def em(e: E) -> str:
    match e:
        case E.A3: return "a"
        case E.B: return "b"
print(em(E.A2), em(E.B), list(E))
def f_a(b: int = 1 + 1): return b
def h(a_b: int = 2 + 2): return a_b
print(f_a(), h())
class A:
    b__x = 3
class A__b:
    x = 5
print(A().b__x, A__b().x)
def t(x=(1, 2), y=b"q", z=-1, w=2**3, v=1 << 70, u=()): return x, y, z, w, v, u
k = t
print(k(), t(3), (lambda q: q())(t))
def n(x=NotImplemented): return x
m = n
print(n(), m(), m(NotImplemented), type(NotImplemented), type(NotImplemented).__name__)
def last(x: bytes = b"abc", y: tuple[int, int] = (1, 2)): return x, y
p = last
print(p())
