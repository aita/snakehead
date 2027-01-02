# snakehead: mode=python
# _asdict, _make, count and index of a namedtuple, called on what the compiler knows and on what it does not.
import collections
from typing import NamedTuple
P = collections.namedtuple("P", ["x", "y"], defaults=[0])
print(P(1)._asdict(), P(1, "a")._asdict()["y"])


def f(p): return p._asdict(), p._fields, p.count(1), p.index(1), type(p)._make((3, 4)), [p._replace(x=9)]
print(f(P(1, 1)))


class Q(NamedTuple):
    a: int
    b: str = "z"
    def both(self): return (self.a, self.b)
q = Q(1)
print(q._asdict(), Q._fields, q.both(), Q._make((2, "k")), dict(zip(q._fields, q)), q._replace(b="y"), Q.__name__)
