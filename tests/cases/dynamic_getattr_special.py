# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""getattr() of __dict__ and __class__, which every object with fields, and every object, has."""


class V:
    def __init__(self, n):
        self.n = n


class Slots:
    __slots__ = ("a",)


def got(o):
    return getattr(o, "__dict__", None), getattr(o, "__class__", None).__name__, getattr(o, "__dict__", {})


for v in [V(3), 3, "a", None, [1], Slots()]:
    print(got(v))
v = V(4)
print(getattr(v, "__class__") is V, getattr(v, "__class__")(5).n, getattr(v, "__dict__"))
getattr(v, "__dict__")["m"] = 1
getattr(v, "__dict__", None)["n"] = 7
print(v.n, getattr(v, "m", None), sorted(getattr(v, "__dict__", None).items()))


class Point:
    def __init__(self, x, y=0):
        self.x = x
        self.y = y

    def moved(self, by):
        return self.__class__(self.x + by, y=self.y)


class Named(Point):
    pass


for p in (Point(1, 2), Named(3)):
    q = p.moved(1)
    print(type(q).__name__, q.x, q.y, p.__class__(9).x, p.__class__.__name__)
