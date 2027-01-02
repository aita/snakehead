# snakehead: mode=python
# The fields and the methods of a namedtuple by names that are computed: what such a name may be makes one of values of other types.
from collections import namedtuple
P = namedtuple("P", "x y")
class Q(namedtuple("Q", "x y")):
    def s(self): return self.x + self.y
def f(p, n): return getattr(p, n)
q = Q(1, 2)
for n in q._fields: print(f(q, n) + 1)
print(f(P(1, "b"), "" + "y"), P(1, "c")[1])
r = f(Q(1, 2), "_rep" + "lace")(y=2.5)
print(r.s(), q.s(), f(Q(3, 4), "_as" + "dict")(), getattr(q, "s")())
R = namedtuple("R", "x y")
print(R(None, "b" * 2).y, getattr(R, "_ma" + "ke")([None, [3]]).y)
