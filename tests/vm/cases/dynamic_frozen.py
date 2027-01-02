# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A frozen dataclass of dynamic code: an object an untyped name holds, compared and hashed by its fields.
import copy
from dataclasses import FrozenInstanceError, dataclass
from typing import NamedTuple


@dataclass(frozen=True)
class P:
    x: int
    y: int = 0

    def total(self):
        return self.x + self.y


@dataclass(frozen=True)
class Q:
    name: str
    at: P = P(0)


@dataclass(frozen=True, order=True)
class R:
    name: str
    n: int = 0


class N(NamedTuple):
    a: P
    b: object


def total(q):
    return q.x + q.y


def attempt(f):
    try:
        print(f())
    except (AttributeError, TypeError) as e:
        print(type(e).__name__, e, isinstance(e, FrozenInstanceError))


def main():
    p = P(1)
    q = P(1, 0)
    print(p, p.x, p == q, p is q, p is p, hash(p) == hash(q), {p: 1}[q], len({p, q, P(2)}), p != P(2))
    ps = [p, P(3, 4)]
    ps.append(None)
    print(ps, total(p), [a.total() for a in ps if a is not None], isinstance(p, P), type(p).__name__)
    attempt(lambda: setattr(p, "x", 5))
    attempt(lambda: setattr(p, "z", 5))
    print(p, sorted([R("b"), R("a", 2), R("a")]), R("a") < R("b"), Q("a"), max([Q("a"), Q("c")], key=lambda v: v.name), Q("a").at is Q("b").at)
    d = {P(1): "one", P(2): "two"}
    print(d[P(2)], P(5) in d, d)


main()


def copies():
    p = Q("a", P(3))
    n = N(P(1), [P(2)])
    c = copy.deepcopy(n)
    print(copy.copy(p), copy.deepcopy(p), c, c.b is n.b, c == n)


copies()
