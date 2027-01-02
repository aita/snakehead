# SPDX-License-Identifier: MIT
# snakehead: mode=python
# An `if` that asks an object what it is, by a method that each class answers with True or False
# (docs/design/flow-types.md, 16).


class Vec:
    def __init__(self, x, y):
        self.x = x
        self.y = y

    def __sub__(self, o):
        if o.is_point():
            raise TypeError("a point from a vector")
        return Vec(self.x - o.x, self.y - o.y)

    def is_point(self):
        return False

    def scale(self, k):
        return Vec(k * self.x, k * self.y)

    def __repr__(self):
        return "Vec(%s, %s)" % (self.x, self.y)


class Point:
    def __init__(self, x, y):
        self.x = x
        self.y = y

    def __sub__(self, o):
        if o.is_point():
            return Vec(self.x - o.x, self.y - o.y)
        else:
            return Point(self.x - o.x, self.y - o.y)

    def is_point(self):
        return True

    def __repr__(self):
        return "Point(%s, %s)" % (self.x, self.y)


class Ray:
    def __init__(self, start, end):
        self.start = start
        self.way = end - start

    def at(self, t):
        return self.way.scale(t)


class Odd(Vec):
    """Its answer is not one constant."""

    def is_point(self):
        return self.x > 1


class Own(Vec):
    """An object with an answer of its own."""

    def __init__(self, x, y):
        super().__init__(x, y)
        self.is_point = lambda: True


class Below(Vec):
    pass


def kind(a):
    if not a.is_point():
        return "vector"
    return "point"


def first_time(ts):
    """None where there is none: what a scale() is then given."""
    for t in ts:
        if t is not None:
            return t
    return None


def tried(f):
    try:
        print(f())
    except (TypeError, AttributeError) as e:
        print(type(e).__name__, e)


r = Ray(Point(1, 2.5), Point(4, 8))
print(r.way, r.at(2), r.at(0.5), r.at(first_time([None, 1.5])))
tried(lambda: r.at(first_time([None])))
print(Vec(1, 2) - Vec(0.5, 1))
tried(lambda: Vec(1, 2) - Point(1, 2))
tried(lambda: Point(1, 2) - None)
print([kind(a) for a in (Vec(1, 1), Point(1, 1), Odd(1, 1), Odd(2, 1), Own(1, 1), Below(3, 3))])
