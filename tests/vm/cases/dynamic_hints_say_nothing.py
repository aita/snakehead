# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Hints that the values contradict: CPython reads none of them, and the values stay what they are."""
from __future__ import annotations
from dataclasses import dataclass, field, InitVar, KW_ONLY
from typing import TYPE_CHECKING, ClassVar, Generic, TypeVar, NamedTuple, TypedDict, Final
from functools import singledispatch
if TYPE_CHECKING:
    from nowhere import Thing
T = TypeVar("T")
def half(x: float) -> float: return x
def opt(n: int = None) -> Thing: return n
class Box(Generic[T]):
    size: ClassVar[int] = 3
    def __init__(self, v: T): self.v: T = v
class Box2[U]:
    def __init__(self, v: U) -> None: self.v = v
@dataclass
class P:
    x: float
    y: int = 0
    _: KW_ONLY
    z: list[int] = field(default_factory=list)
    K: ClassVar[int] = 5
    w: InitVar[int] = 1
    def __post_init__(self, w: int): self.q: str = w
class N(NamedTuple):
    a: int
    b: str = "b"
class D(TypedDict, total=False):
    k: int
LIMIT: Final = 10
LIMIT = 11
total: float = 0
def f(flag: bool) -> str:
    y: int
    if flag: y = 1
    return y
print(half(7), opt(), Box(1).v, Box("a").v, Box[int]("s").v, Box2(1).v, Box2[int](None).v, Box.size)
print(P(1), P(2, True, z=[1], w=9).q, P.K, N("x", 3), D(k="no"), total, LIMIT, f(True))
try: f(False)
except UnboundLocalError as e: print(e)
@singledispatch
def s(x): return "any"
@s.register
def _(x: int): return "int"
@s.register
def _(x: list): return "list"
print(s(1), s([]), s("a"))
xs: list[int] = [1, 2.5]
xs.append("t")
d: dict[str, int] = {}
d[1] = "a"
print(xs, d, half("text"), half([1]))
