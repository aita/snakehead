# SPDX-License-Identifier: MIT
# snakehead: mode=python
# NamedTuple and namedtuple() of dynamic code: objects that behave as tuples (Dynamic.named_tuples), and
# match statements on values whose type only the run tells.
import collections
import json
from collections import defaultdict, namedtuple
from dataclasses import dataclass
from typing import NamedTuple

P = namedtuple("P", ["x", "y"])
Q = namedtuple("Q", "a b, c", defaults=[3])
Empty = collections.namedtuple("Empty", [])


class R(NamedTuple):
    """Its docstring"""
    x: int
    y: int = 3

    def total(self):
        return self.x + self.y

    @property
    def neg(self):
        return R(-self.x, -self.y)


class S(R):
    def name(self):
        return "s"


@dataclass
class Node:
    left: object
    right: object = None

    @property
    def both(self):
        return (self.left, self.right)


def attempt(f):
    try:
        print(f())
    except (AttributeError, TypeError, ValueError, IndexError) as e:
        print(type(e).__name__, e)


def f(x, y):
    return x * 10 + y


def tuples():
    p = P(1, y=2)
    print(p, p.x, p[1], p[-1], p[0:1], p[::-1], len(p), type(p).__name__)
    a, b = p
    print(a + b, p == (1, 2), (1, 2) == p, p != (1, 3), p < (1, 3), P(0, 1) < p, p == [1, 2])
    print(isinstance(p, tuple), isinstance(p, P), isinstance((1, 2), P), isinstance(p, (list, tuple)))
    print(p._replace(x=5), p._asdict(), p._fields, P._fields, P._make([7, 8]), Empty(), Q(1, 2), Q(1, 2, c=4))
    attempt(lambda: setattr(p, "x", 3))
    attempt(lambda: p._replace(q=1))
    attempt(lambda: p[5])
    print({p: 1}[(1, 2)], {(1, 2): 1}[p], len({p, (1, 2), P(1, 2)}), hash(p) == hash((1, 2)))
    print(p + (3,), (0,) + p, p * 2, 1 in p, 9 in p, p.index(2), p.count(1), tuple(p), list(p), max(p))
    print(sorted([P(2, 1), P(1, 1)]), json.dumps([p, R(1)]), f(*p), f(**p._asdict()))
    for x, y in [p, P(3, 4)]:
        print(x, y)
    r = R(1)
    print(r, r.total(), r.neg, r == (1, 3), S(4).total(), S(4).name(), S(4), min([R(3), R(1)], key=lambda v: v.x))


def kind(v):
    match v:
        case []:
            return "empty"
        case [1, _]:
            return "one, any"
        case R(x=x, y=3):
            return ("R", x)
        case P(x, y) if x == y:
            return ("diagonal", x)
        case (a, b):
            return ("pair", a, b)
        case [a, *rest, 0]:
            return ("ends in 0", a, rest)
        case [a, *_]:
            return ("many", a)
        case {"k": k, **more}:
            return ("k", k, more)
        case {}:
            return "dict"
        case Node(left=None):
            return "no left"
        case Node(Node(x), y):
            return ("nested", x, y)
        case Node(both=(a, b)):
            return ("both", a, b)
        case str(s):
            return ("str", s)
        case bool():
            return "bool"
        case int() | float():
            return "num"
        case None:
            return "none"
        case set() as s:
            return ("set", len(s))
        case _:
            return "?"


def matches():
    d = defaultdict(int)
    d["k"] = 1
    for v in [[], (), [1, 2], (3, 4), [1, 2, 3], (5, 6, 0), range(3), {"k": 5, "z": 1}, {}, {"q": 1}, d, P(2, 2), P(2, 3), R(8), R(8, 9),
              Node(None), Node(Node(1), 2), Node(1, 2), "ab", "", True, 1, 2.5, None, {1, 2}, len]:
        print(kind(v))


tuples()
matches()
