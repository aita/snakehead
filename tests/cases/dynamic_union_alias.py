# snakehead: mode=python
"""T = int | str at the top of a module: isinstance() of it, alone or among others, and a hint."""
T = int | str
U = T | None
def f(x): return isinstance(x, T), isinstance(x, U), isinstance(x, (int, T)), isinstance(x, (T, float)), isinstance(x, (list, U))
for x in [1, "a", None, 1.5, [1], True]: print(f(x))
from typing import Union, Optional
V = Union[int, str]
W = Optional[str]
def h(x):
    if isinstance(x, V): return "V"
    return "W" if isinstance(x, W) else "no"
print(h(1), h("a"), h(None), h(1.5))
class A: pass
class B(A): pass
class D: pass
AB = A | D
def g(x): return isinstance(x, AB)
print(g(B()), g(D()), g(3))
def k(x: T, y): return x, y
print(k(1, 2), k("a", None))
FLAGS = 1 | 2
print(FLAGS)
