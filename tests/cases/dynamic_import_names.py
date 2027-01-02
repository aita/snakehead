# snakehead: mode=python
# singledispatch, total_ordering and the Enum mixins by the names that imports give them, and classes of one name.
import enum
from dataclasses import dataclass, field
from functools import singledispatch as sd, total_ordering as to
import functools as ft
class Out:
    @dataclass
    class In:
        xs: list = field(default_factory=lambda: [1])
        n: int = 0
@dataclass
class In:
    xs: list = field(default_factory=lambda: [2])
print(Out.In(), In(), Out.In(n=3))
@sd
def show(x): return "any"
@show.register
def _(x: int): return "int"
@ft.singledispatch
def show2(x): return "any"
@show2.register
def _(x: str): return "str"
print(show(1), show("a"), show2("a"), show2(1))
@to
class V:
    def __init__(self, v): self.v = v
    def __eq__(self, o): return self.v == o.v
    def __lt__(self, o): return self.v < o.v
print(V(1) >= V(1), V(2) > V(1))
class S(str, enum.Enum):
    A = "a"
    def up(self): return self.value.upper()
class N(int, enum.Enum):
    ONE = 1
print(S.A.up(), S.A == "a", N.ONE + 1, str(S.A), f"{N.ONE}")
