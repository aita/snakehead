# SPDX-License-Identifier: MIT
"""copy.deepcopy of an object with a field of each kind that is copied, and of a cycle."""
import copy
from collections.abc import Callable
from dataclasses import dataclass, field
from enum import Enum
from typing import Any


class Color(Enum):
    RED = 1
    BLUE = 2


def hello() -> int:
    return 5


@dataclass
class P:
    x: int = 1


class Tree:
    def __init__(self, name: str, up: "Tree | None" = None) -> None:
        self.name = name
        self.up = up
        self.kids: list[Tree] = []
        self.c = Color.RED
        self.t = (1, "a", 2.5)
        self.tp = (P(3), 4)
        self.tt: tuple[int, ...] = (1, 2, 3)
        self.o: int | None = None
        self.u: int | str = "u"
        self.b = b"ab"
        self.f: Callable[[], int] = hello
        self.any: Any = {"k": [1]}
        self.ps = [P(1), P(2)]
        self.pairs = [(1, "x"), (2, "y")]
        self.big = 10**30
        self.fl = [1.5]
        self.bs = [True]
        self.d: dict[str, Any] = {"p": 1}


def main() -> None:
    r = Tree("r")
    k = Tree("k", r)
    r.kids.append(k)
    k.o = 4
    s = copy.deepcopy(r)
    k.name = "changed"
    r.ps[0].x = 9
    r.tp[0].x = 8
    print(s.name, s.kids[0].name, s.kids[0].up is s, s.c is Color.RED, s.t, s.tp, s.tt, s.o, s.u, s.b, s.f(), s.ps, s.pairs, s.big, s.fl, s.bs, len(s.d))
    s2 = copy.copy(r)
    print(s2.name, s2.ps == r.ps, s2.kids[0] is k)


main()
