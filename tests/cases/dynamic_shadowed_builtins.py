# snakehead: mode=python
# Definitions of the program's own named len, list, tuple, getattr, hasattr, format and dict: what the compiler makes of a
# redirect_stdout, a total_ordering, a pattern or a cached_property calls the built-in ones.
import contextlib as cl, io, functools as ft, itertools as it, sys as system, enum as en
from contextlib import redirect_stdout as rs
from functools import wraps as w, total_ordering as to
from dataclasses import dataclass, field
from abc import ABC as A, abstractmethod
def len(x): return "mylen"
def list(*a): return "mylist"
def tuple(*a): return "mytuple"
def getattr(*a): return "mygetattr"
buf = io.StringIO()
with rs(buf): print("in", *[1, 2])
with cl.redirect_stdout(buf): print("in2")
print(repr(buf.getvalue()))
def deco(f):
    @w(f)
    def inner(*a, **k): return f(*a, **k)
    return inner
def deco2(f):
    @ft.wraps(f)
    def inner(*a, **k): return f(*a, **k)
    return inner
@deco
@deco2
def named(a, b=2):
    "doc"
    return a + b
print(named(1), named.__name__)
@ft.total_ordering
class V:
    def __init__(self, v): self.v = v
    def __eq__(self, o): return self.v == o.v
    def __gt__(self, o): return self.v > o.v
print(V(1) <= V(1), V(2) < V(1))
class Shape(A):
    @abstractmethod
    def area(self): ...
class Sq(Shape):
    def area(self): return 4
try: Shape()
except TypeError as e: print(e)
print(Sq().area())
class P:
    def __getattr__(self, n): return "got " + n
print(P().zip, P().x)
class Outer:
    class P:
        def __getattr__(self, n): return "inner " + n
    class E(str, en.Enum):
        A = "a"
print(str(Outer.E.A), f"{Outer.E.A}", Outer.P().x, Outer.E.A.value, Outer.E.A == "a")
class Seq:
    def __init__(self, xs): self.xs = xs
    def __getitem__(self, i): return ("slice", i.start, i.stop, i.step) if isinstance(i, slice) else self.xs[i]
print(Seq([1, 2, 3])[1:], Seq([1, 2])[0], Seq([1])[::2])
print((lambda *a, k=1: (a, k))(1, 2, k=3))
def pr(*a, **k): print(*a, **k)
pr(1, 2, sep="+", end="!\n", file=system.stdout)
def g(n):
    e = 1
    try: raise KeyError("boom")
    except (ValueError, n) as e: print("c", e)
    try: print(e)
    except UnboundLocalError as x: print(x)
g(KeyError)
class M:
    __match_args__ = ("a", "b")
    def __init__(self, a, b): self.a = a; self.b = b
def mm(x):
    match x:
        case M(1, b): return b
        case M(a=a, b=2): return a
    return None
print(mm(M(1, 7)), mm(M(8, 2)), mm(4))
def bad(x):
    if x == 2: raise ValueError("two")
    return x < 5
tw = it.takewhile(bad, [1, 2, 3, 9, 1])
print(next(tw))
try: next(tw)
except ValueError as e: print(e)

print([*it.takewhile(lambda v: v < 2, [1, 2, 1])])
from functools import cached_property
def hasattr(*a): return True
def format(*a): return "myformat"
def dict(*a, **k): return {}
class CC:
    @cached_property
    def v(self): print("made"); return 3
c = CC(); print(c.v, c.v)
class E2(int, en.Enum):
    ONE = 1
print(f"{E2.ONE}", "%s" % E2.ONE, E2.ONE + 1)
