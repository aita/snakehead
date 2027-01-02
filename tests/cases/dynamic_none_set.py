# SPDX-License-Identifier: MIT
# snakehead: mode=python
# None that setattr() of a computed name, or a method of an object of no known class, gives where a hint of dynamic code says another type.
from typing import Callable


class P:
    def __init__(self, n: int) -> None:
        self.n = n


def pick(i: int) -> P | None:
    return P(i) if i > 0 else None


def num(i: int) -> int | None:
    return i if i > 0 else None


def tried(f: Callable[[], object]) -> None:
    try:
        print("gives", f())
    except (TypeError, AttributeError) as e:
        print(type(e).__name__, e)


class Q:
    def __init__(self) -> None:
        self.p: P = P(1)
        self.k: int = 2

    def put(self, p: P, k: int = 1) -> None:
        self.p = p
        self.k = k


q = Q()
for n, v in [("p", pick(0)), ("k", num(0))]:
    setattr(q, n, v)
print(q.p, q.k)


def use(o, i):
    o.put(pick(i), num(i))
    return o.p


tried(lambda: use(q, 0))
print(q.k)
tried(lambda: use(q, 3).n)
m = getattr(q, "put")
m(pick(0))
print(q.p, q.k)
