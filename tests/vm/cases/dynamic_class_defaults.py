# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What a class itself has of its fields: the default of a dataclass's, and never that of an __init__'s parameter."""
from dataclasses import dataclass, field
from enum import Enum
from typing import Any, NamedTuple


class Col(Enum):
    RED = 1


@dataclass
class D:
    x: int
    y: int = 4
    f: float = 2.0
    t: tuple[int, int] = (1, 2)
    e: Col = Col.RED
    n: int | None = None
    s: str = "q"
    a: Any = 5
    k: int = field(default=8, kw_only=True)
    w: list = field(default_factory=list)
    v: int = field(default=7, init=False)


@dataclass
class E(D):
    y: int = 9
    q: int = 2


class F(E):
    def __init__(self, zz=1):
        super().__init__(1)
        self.zz = zz


@dataclass(slots=True)
class G:
    p: int = 3


@dataclass(init=False)
class H:
    p: int = 3

    def __init__(self, p: int = 4) -> None:
        self.p = p


class P:
    c = 5

    def __init__(self, a, b=3):
        self.a = a
        self.b = b


for c in (D, E, F, G, H, P):
    for n in ("x", "y", "f", "t", "e", "n", "s", "a", "k", "w", "q", "zz", "p", "b", "c", "v"):
        if c is G and n == "p":
            continue
        print(c.__name__, n, hasattr(c, n), getattr(c, n, "none"))


class T(NamedTuple):
    first: int
    second: int = 1


print([hasattr(T, name) for name in ("first", "second", "third")])
