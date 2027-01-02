# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What NamedTuples and frozen dataclasses refuse, x, *rest = q, and _fields and _make of the class
from dataclasses import dataclass
from typing import NamedTuple


class Q(NamedTuple):
    a: int
    b: str = "b"


@dataclass(frozen=True)
class F:
    x: int


def t(f, *a, **k):
    try:
        print(f(*a, **k))
    except Exception as e:
        print(type(e).__name__, e)


def main():
    mk, mf = [Q, F]
    q, f = mk(1), mf(2)
    t(q._replace, 1)
    t(lambda: q._replace(1, a=2))
    t(lambda: setattr(f, "nope", 1))
    t(lambda: setattr(q, "nope", 1))

    def d1():
        f.zz = 1

    def d2():
        q.zz = 1

    t(d1)
    t(d2)
    x, *rest = q
    print(x, rest)
    *rest, x = q
    print(x, rest)
    t(lambda: mk._fields)
    t(lambda: Q._fields)
    t(lambda: mk._make([1, "c"]))
    t(lambda: Q._make([1, "c"]))
    t(lambda: mk._make([1]))
    t(lambda: mk._make([1, 2, 3]))
    t(lambda: Q._make((5, "z"))._replace(a=6))


main()
