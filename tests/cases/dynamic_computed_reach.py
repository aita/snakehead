# SPDX-License-Identifier: MIT
# snakehead: mode=python
# getattr() and setattr() of names that are computed: what they reach has the values that they give, and a class that they do not reach keeps its types.
import functools


class Visitor:
    def __init__(self, depth):
        self.depth = depth
        self.log = []

    def visit(self, node):
        return getattr(self, "visit_" + node.kind, self.other)(node)

    def visit_num(self, node):
        self.log.append(node.value)
        return node.value

    def visit_add(self, node):
        self.depth += 1
        return self.visit(node.left) + self.visit(node.right)

    def other(self, node):
        return "no " + node.kind


class Node:
    def __init__(self, kind, value=None, left=None, right=None):
        self.kind = kind
        self.value = value
        self.left = left
        self.right = right


class Bag:
    """Every attribute by a computed name."""
    limit = 10

    def __init__(self, **given):
        self.count = 0
        for k, v in given.items():
            setattr(self, k, v)

    def size(self):
        return self.count

    @property
    def twice(self):
        return self.count * 2

    @twice.setter
    def twice(self, v):
        self.count = v // 2


class Plain:
    """No computed name reaches it."""

    def __init__(self, x, name):
        self.x = x
        self.name = name

    def move(self, d):
        self.x += d
        return self.x


class Base:
    def __init__(self):
        self.a = 1

    def set(self, n, v):
        setattr(self, "opt_" + n, v)

    def get(self, n):
        return getattr(self, "opt_" + n, None)


class Below(Base):
    opt_b = "class's"

    def __init__(self):
        super().__init__()
        self.opt_a = 5


class Holder:
    def __init__(self):
        self.it = Plain(7, "held")
        self.n = 3


def fields(o, names):
    return [getattr(o, n) for n in names]


def both(o, n, v):
    setattr(o, n, v)
    return getattr(o, n)


def tries(f, *a):
    try:
        return f(*a)
    except (AttributeError, TypeError) as e:
        return type(e).__name__


v = Visitor(0)
tree = Node("add", None, Node("num", 2), Node("add", None, Node("num", 3), Node("num", 4)))
print(v.visit(tree), v.depth, v.log, v.visit(Node("mul")))
b = Bag(count=4, tag="x")
print(b.count, b.tag, b.size(), b.twice, b.limit)
b = Bag(count="text", twice=9, limit=None)
print(b.count, b.size(), b.limit, Bag.limit)
b = Bag(size=lambda: "own")
print(b.size(), b.count)
p = Plain(1, "p")
print(p.move(2), p.x, p.name)
o = Below()
print(o.opt_a + 1, o.get("a"), o.get("b"), o.opt_b, o.get("c"))
o.set("a", "text"); o.set("b", 2.5)
print(o.opt_a, o.get("a"), o.opt_b, Below.opt_b, o.a)
h = Holder()
got = fields(h, ["it", "n"])
got[0].x = "changed"
print(h.it.x, got[1] + 1, h.it.name)
print(both(Holder(), "n", "s"), both(Holder(), "new", [1]), tries(both, None, "x", 1) != "", tries(fields, None, ["x"]))
for name in ("x", "name"):
    setattr(p, name, name * 2)
print(p.x, p.name, [hasattr(p, n) for n in ("x", "y", "move")])
print(functools.reduce(lambda a, n: getattr(a, n), ["it", "x"], h))
