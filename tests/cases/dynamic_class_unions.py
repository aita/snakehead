# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Names that hold objects of two classes with no base of their own, tuples whose items are ints here and floats there, and
# the operators of objects whose class is known (docs/design/flow-types.md, 13).


class Vector:
    def __init__(self, x, y):
        self.x = x
        self.y = y

    def __add__(self, o):
        if o.is_point():
            return Point(self.x + o.x, self.y + o.y)
        return Vector(self.x + o.x, self.y + o.y)

    def __sub__(self, o):
        o.must_be_vector()
        return Vector(self.x - o.x, self.y - o.y)

    def __mul__(self, k):
        if isinstance(k, Vector):
            return self.x * k.x + self.y * k.y
        if isinstance(k, (int, float)):
            return Vector(self.x * k, self.y * k)
        return NotImplemented

    def is_point(self):
        return False

    def must_be_vector(self):
        return self

    def length2(self):
        return self.x * self.x + self.y * self.y

    def __repr__(self):
        return "Vector(%s, %s)" % (self.x, self.y)


class Point:
    def __init__(self, x, y):
        self.x = x
        self.y = y

    def __sub__(self, o):
        if o.is_point():
            return Vector(self.x - o.x, self.y - o.y)
        return Point(self.x - o.x, self.y - o.y)

    def is_point(self):
        return True

    def must_be_vector(self):
        raise TypeError("points are no vectors")

    def __repr__(self):
        return "Point(%s, %s)" % (self.x, self.y)


class Late(Vector):
    def __sub__(self, o):
        return Late(self.x, 0)

    def __repr__(self):
        return "Late(%s)" % self.x


class Scaled:
    def __init__(self, k):
        self.k = k

    def __rmul__(self, v):
        return Vector(v.x * self.k, v.y * self.k)


class Circle:
    def __init__(self, r):
        self.r = r

    def area(self):
        return 3 * self.r * self.r

    def hit(self, d):
        if d > self.r:
            return None
        return self.r - d


class Square:
    def __init__(self, side):
        self.side = side

    def area(self):
        return self.side ** 2

    def hit(self, d):
        return 1 / d if d else None


def tried(f):
    try:
        return f()
    except (TypeError, AttributeError) as e:
        return type(e).__name__ + ": " + str(e)


def colour(n):
    if n > 2:
        return (0, 0, 0)
    c = (0, 0, 0)
    for k in range(n):
        c = mixed(c, 0.5, (k, 1, 0.25))
    return c


def mixed(a, k, b):
    return (a[0] + k * b[0], a[1] + k * b[1], a[2] + k * b[2])


def nearest(shapes, d):
    best = None
    for s in shapes:
        h = s.hit(d)
        if h is not None and (best is None or h < best[1]):
            best = (s, h)
    return best


def resized(shapes):
    some = shapes[0]
    for s in shapes:
        if s.area() > some.area():
            some = s
    some.size = 7
    print(type(some).__name__, some.size, tried(lambda: some.r))


def main():
    v, p = Vector(1, 2.5), Point(0.5, 1)
    print(v + v, v + p, p - p, p - v, v - v, (p - p).length2())
    print(tried(lambda: v - p), tried(lambda: (p - v).length2()))
    print(v * 2, v * v, v * Scaled(3), tried(lambda: v * "a"))
    late = [Late(3, 4), v]
    print([a - v for a in late], [a + v for a in late])
    shapes = [Circle(1), Square(2.5), Circle(0.5)]
    print([s.area() for s in shapes], sum(s.area() for s in shapes))
    print([type(s).__name__ for s in shapes if isinstance(s, Circle)])
    for d in (0, 0.5, 0.75, 4):
        found = nearest(shapes, d)
        print(d, None if found is None else (type(found[0]).__name__, found[1]))
    print([colour(n) for n in range(4)])
    resized(shapes)


main()
