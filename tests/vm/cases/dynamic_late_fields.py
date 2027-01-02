# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Attributes that no __init__ sets: fields of the class where every value stored has one type (semantic/late_fields.ml)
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
print(read(a), hasattr(a, "color"), getattr(a, "color", "none"))
a.used = False
print(a.used)
a.paint(3)
print(read(a), hasattr(a, "color"), a.near)
b.paint(4)
a.link(b)
b.link(a)
print(a.near[0].pos, a.friend.color, b.friend.pos, [s.pos for s in b.near])
c = copy.copy(a)
c.color += 10
print(a.color, c.color, c.friend is b)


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
    print(type(o).__name__, o.n if hasattr(o, "n") else "no n")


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
print(n.one + n.two, n.three)
setattr(n, "one", "text")
print(n.one)


def never(o):
    o.unseen = 1


class Quiet:
    def put(self):
        self.a = 1


q = Quiet()
q.put()
print(q.a, hasattr(q, "b"))

p = Square(9)
p.friend = None
print(p.friend)


class Holder:
    def put(self, text):
        self.text = text
        self.words = None

    def split(self):
        if self.text:
            self.words = self.text.split()
        return self.words


hs = [Holder(), Holder(), Holder()]
for h, text in zip(hs, ("a b", None, "")):
    h.put(text)
    print(h.text, h.words, h.split(), h.words is None)


class Node:
    def __init__(self):
        self.next = None


class Leaf(Node):
    def tie(self, o):
        self.next = o
        self.tag = "t"


class Bud(Leaf):
    def __init__(self):
        super().__init__()
        self.tag = None


for node in (Node(), Leaf(), Bud()):
    print(node.next, getattr(node, "tag", "none"))
    if isinstance(node, Leaf):
        node.tie(node)
        print(node.next is node, node.tag)
