# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The quick ways through small functions, expressions and loops (docs/design/quick-functions.md), and where each leaves for the body: big
ints, bools, other classes, attributes of an object's own, exceptions, and what must not have happened before them."""
import math


class Vec(object):
    def __init__(self, x, y):
        self.x = x
        self.y = y

    def dot(self, other):
        return self.x * other.x + self.y * other.y

    def scale(self, k):
        return Vec(k * self.x, k * self.y)

    def length(self):
        return math.sqrt(self.dot(self))

    def unit(self):
        return self.scale(1.0 / self.length())

    def __add__(self, other):
        return Vec(self.x + other.x, self.y + other.y)

    def __eq__(self, other):
        return self.x == other.x and self.y == other.y

    def move(self, dx, dy):
        self.x = self.x + dx
        self.y = self.y + dy

    def kind(self):
        return "vec"

    def told(self):
        return self.kind()


class Loud(Vec):
    def kind(self):
        return "loud"


def show(f, *args):
    try:
        r = f(*args)
    except Exception as e:
        print(type(e).__name__, e)
        return
    if isinstance(r, Vec):
        print(type(r).__name__, repr(r.x), repr(r.y))
    else:
        print(type(r).__name__, repr(r))


big = 2 ** 61
values = [(3, 4), (3.0, 4), (0.5, -0.0), (big, big), (True, 2), (2 ** 53, 1.0), (2 ** 53 + 1, 1.0), (1e308, 1e308), (0, 0), (-0.0, 0), ("a", 1), (None, 2)]
for x, y in values:
    v = Vec(x, y)
    show(v.dot, Vec(2, 3))
    show(v.scale, 2)
    show(v.length)
    show(v.unit)
    show(lambda: v + Vec(1, 0.5))
    show(lambda: v == Vec(x, y))


# a store that must wait: the second addition fails, and the first is done, as in the body
def fails_late(v):
    v.move(1, "b")


v = Vec(1, 2)
show(fails_late, v)
show(lambda: v)
v = Vec(1, 2)
v.move(big, big)
v.move(big, big)
show(lambda: v)

# a method of the object's own, a class below, a method replaced later
u = Vec(1, 2)
print(u.told(), Loud(1, 2).told())
u.kind = lambda: "own"
print(u.told())
w = Loud(3, 4)
w.kind = lambda: "own too"
print(w.told(), Loud(3, 4).told())


class Shape(object):
    def __init__(self, at, size):
        self.at = at
        self.size = size


class Disc(Shape):
    def hit(self, p):
        d = Vec(p.x - self.at.x, p.y - self.at.y)
        return self.size * self.size - d.dot(d)


class Box(Shape):
    def hit(self, p):
        if abs(p.x - self.at.x) <= self.size:
            return self.size - abs(p.y - self.at.y)
        return None


class Odd(object):
    def hit(self, p):
        return "odd"


# a loop with what no round changes before it, one way for each class, None, a break and a return
def first(shapes, p):
    best = None
    n = 0
    for s in shapes:
        n += 1
        t = s.hit(p.unit())
        if t is not None and t > 0:
            if best is None or t < best:
                best = t
    return best, n


def any_hit(shapes, p):
    for s in shapes:
        t = s.hit(p.unit())
        if t is not None and t > 0.5:
            return True
    return False


shapes = [Disc(Vec(0, 0), 2), Box(Vec(1, 1), 1), Disc(Vec(5, 5), 1.5), Box(Vec(9, 9), big)]
for p in (Vec(1, 1), Vec(3.0, 4.0), Vec(0, 0)):
    show(first, shapes, p)
    show(any_hit, shapes, p)
show(first, [], Vec(0, 0))
show(any_hit, [], Vec(0, 0))
show(first, shapes + [Odd()], Vec(1, 1))
show(first, shapes[:1] + [3], Vec(1, 1))


def counted(n, start):
    total = start
    i = 0
    while i < n:
        if i % 3 == 0:
            total += i * 2
        else:
            total -= 1
        i += 1
    return total, i


for start in (0, 0.5, big * 2 - 5, True):
    show(counted, 20, start)
show(counted, "a", 0)


# the same comparison again, and the values it is made of read once
class Edge(object):
    def __init__(self, a, b):
        self.a, self.b = a, b
        self.way = 1

    def out(self):
        if self.way == 1:
            return self.b
        return self.a

    def into(self):
        if self.way == 1:
            return self.a
        return self.b

    def carry(self):
        self.out().x = self.into().x


for way in (1, 1.0, True, 0, -1, "1", None):
    e = Edge(Vec(1, 2), Vec(3, 4))
    e.way = way
    e.carry()
    show(lambda: e.a)
    show(lambda: e.b)


def deep(v, n):
    if n == 0:
        return v.length()
    return deep(v, n - 1)


show(deep, Vec(3, 4), 50)


# an argument that is given by its name alone, and one too many or too few
class Put(object):
    def __init__(self, x):
        self.x = x

    def put(self, a, *, b=1):
        return self.x + a + b

    def get(self, a, b):
        return self.x + a + b


def put_two(o):
    return o.put(1, 2)


def put_one(o):
    return o.put(1)


def get_three(o):
    return o.get(1, 2)


def get_two(o):
    return o.get(1)


def tells(f, o):
    try:
        return f(o)
    except TypeError:
        return "TypeError"


print([tells(f, Put(5)) for f in (put_two, put_one, get_three, get_two)])
