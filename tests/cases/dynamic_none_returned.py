# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A None that is written where a hint of dynamic code says another type: variables, results, the items of displays; names that are never anything else.
from __future__ import annotations
from typing import Callable


class P:
    def __init__(self, n: int) -> None:
        self.n = n


def num(i: int) -> int | None:
    return i if i > 0 else None


def tried(f: Callable[[], object]) -> None:
    try:
        print("gives", f())
    except (TypeError, AttributeError) as e:
        print(type(e).__name__, e)


x: int = None


def local(c: bool) -> int:
    k: int = None
    q: P = None
    if c:
        k = 4
        q = P(k)
    print(k, q is None)
    return k


def ret(c: int) -> int:
    if c == 0:
        return None
    if c == 1:
        return
    return 5


def only() -> P:
    return None


def nothing(v):
    return v


def use(p: P) -> bool:
    return p is None


v = None
w = nothing(None)
print(use(v), use(w), use(nothing(v)))
tried(lambda: local(False) + 1)
tried(lambda: local(True) + 1)
tried(lambda: [ret(0), ret(1), ret(2)])
tried(lambda: only())
tried(lambda: only().n)
print(x)
x = 3
print(x + 1)
xs: list[int] = [1, None, 3]
d: dict[str, P] = {"a": None, "b": P(2)}
t: tuple[int, str] = (None, "a")
xs.append(None)
d["c"] = None
print(xs, d["a"], d["b"].n, t, sorted(d))
tried(lambda: sum(xs))
