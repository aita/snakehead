# snakehead: mode=python
# A dataclass below a class with a __match_args__ of its own: its fields by position.
from dataclasses import dataclass
class Base:
    __match_args__ = ("a", "b")
    a = 1
    b = 2
@dataclass
class D(Base): c: int = 5
@dataclass(match_args=False)
class E(Base): c: int = 5
F = D
class G(D): __match_args__ = ("b",)
def f(x):
    match x:
        case D(q): return q
        case _: return None
def g(x):
    match x:
        case E(q): return q
        case _: return None
def h(x):
    match x:
        case G(q): return q
        case _: return None
print(f(D(6)), g(E(7)), f(F(8)), h(G(9)), G.__match_args__)
