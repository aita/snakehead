# SPDX-License-Identifier: MIT
# snakehead: mode=python
# copy and deepcopy of frozen dataclasses and NamedTuples, whose fields code cannot set
import copy
from dataclasses import dataclass
from typing import Any, NamedTuple


class P(NamedTuple):
    x: int
    ys: list[int]
    any: Any
    z: str = "z"


@dataclass(frozen=True)
class F:
    p: P
    q: P
    d: Any


class Box:
    def __init__(self, v):
        self.v = v
        self.w = v


def main():
    held = [1]
    p = P(1, [2, 3], held)
    a, b = copy.copy(p), copy.deepcopy(p)
    held.append(4)
    print(p, a, b)
    print(a == p, b == p, a is p, type(a).__name__, type(b).__name__, a.any is held, b.any is held)
    f = F(p, p, {"k": 1})
    c, g = copy.copy(f), copy.deepcopy(f)
    held.append(5)
    print(f, c, g)
    print(g.p is g.q, g.p is p, c.p is p, c == f, g == f)
    e = copy.deepcopy(Box(p))
    print(e.v, e.v is e.w, e.v is p)
    print(copy.deepcopy([p, (p, 1), {"a": p}]))
    for o, n in ((p, "x"), (a, "z"), (f, "p"), (g, "d"), (e.v, "ys")):
        try:
            setattr(o, n, 1)
        except AttributeError as err:
            print(type(err).__name__, err)


main()
