# snakehead: mode=python
# class P(namedtuple("P", "x y")), and classes below a NamedTuple: _replace() and _make() give one of their own class.
from collections import namedtuple
from typing import NamedTuple
Base_0 = namedtuple("Base_0", "x y")
class P_0(Base_0):
    def norm(self): return self.x + self.y
p = P_0(1, 2); print(p, p.norm(), p == (1, 2), P_0(y=3, x=1), p._replace(x=5), isinstance(p, tuple), p[0])


class B_1(NamedTuple):
    x: int
    y: int = 2
class P_1(B_1):
    def norm(self): return self.x + self.y
p = P_1(1); print(p, p.norm(), p == (1, 2))


from collections import namedtuple
class Token_2(namedtuple("Token_2", ["kind", "value"], defaults=[None])):
    __slots__ = ()
    def __str__(self): return f"{self.kind}:{self.value}"
t = Token_2("a"); print(t, repr(t), t.value, Token_2("b", 2)); k, v = t; print(k, v)


from collections import namedtuple
import collections
class Point_3(namedtuple("PointBase", "x y")):
    """A point."""
    origin = "o"
    @property
    def r2(self): return self.x ** 2 + self.y ** 2
    def __add__(self, o): return Point_3(self.x + o.x, self.y + o.y)
    @classmethod
    def at(cls, s):
        x, y = map(int, s.split(","))
        return Point_3(x, y)
class Named_3(collections.namedtuple("Named_3", "name")): pass
p = Point_3.at("3,4"); print(p, p.r2, p + Point_3(1, 1), p.origin, Named_3("z"), p < Point_3(3, 5), hash(p) == hash((3, 4)), p._asdict(), Point_3._fields, sorted([Point_3(2, 1), Point_3(1, 9)]))
class Q_3(Point_3):
    def __repr__(self): return "Q_3" + super().__repr__()
q = Q_3(1, 2); print(q, q._replace(y=0), q.r2, type(q._replace(y=0)).__name__, Q_3._make([5, 6]))
