# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Attributes that no __init__ sets, in a program that asks for all of an object: they stay in its dictionary, which has their order
import copy

loose = range(3)


class Square:
    def __init__(self, pos):
        self.pos = pos

    def paint(self, color):
        self.color = color
        self.near = []
        self.used = True

    def link(self, other):
        self.near.append(other)
        self.friend = other


def read(o):
    try:
        return o.color
    except AttributeError as e:
        return str(e)


a, b = Square(1), Square(2)
print(read(a), hasattr(a, "color"), getattr(a, "color", "none"), vars(a))
a.used = False
print(vars(a), sorted(a.__dict__))
a.paint(3)
print(read(a), hasattr(a, "color"), vars(a), a.near)
b.paint(4)
a.link(b)
b.link(a)
print(
    a.near[0].pos, a.friend.color, b.friend.pos, [s.pos for s in b.near], list(vars(b))
)
c = copy.copy(a)
c.color += 10
print(a.color, c.color, c.friend is b, list(vars(c)))


class Kinds:
    def set(self, v):
        self.v = v
        self.w = None

    def later(self):
        self.w = 5


ks = [Kinds(), Kinds(), Kinds()]
for k, v in zip(ks, (1, "s", 2.5)):
    k.set(v)
ks[0].later()
print([(k.v, k.w) for k in ks])


class Base:
    def go(self):
        self.n = 1
        return self


class Derived(Base):
    def __init__(self):
        self.d = "d"

    def more(self):
        self.n = self.n + 1
        self.e = self.n
        return self


class Other(Base):
    n = 7

    def more(self):
        self.e = "text"
        return self


for o in (
    Base().go(),
    Derived().go().more(),
    Other(),
    Other().more(),
    Other().go().more(),
):
    print(type(o).__name__, vars(o), o.n if hasattr(o, "n") else "no n")


class Named:
    def size(self):
        return 3

    def swap(self):
        self.size = lambda: 4


m = Named()
print(m.size())
m.swap()
print(m.size())


class ByName:
    def put(self):
        self.one = 1
        self.two = 2


n = ByName()
n.put()
for name in ("one", "two", "three"):
    setattr(n, name, 10)
n.__dict__["four"] = 4
print(vars(n), n.one + n.two)
setattr(n, "one", "text")
print(n.one, vars(n))


def never(o):
    o.unseen = 1


p = Square(9)
p.friend = None
print(p.friend, vars(p))
