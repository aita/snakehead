# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A name made as the program runs is an attribute of the objects it is used on: what the program knows of the classes of others
stays known (tests/checks/inferred has the types)."""
from dataclasses import dataclass


class Options:
    def __init__(self):
        self.jobs = 1
        self.title = "options"

    def describe(self):
        return self.title, self.jobs

    def apply(self, changes):
        for key in changes:
            setattr(self, key, changes[key])
        return self


@dataclass
class Point:
    x: object = 1
    y: object = 2


class Node:
    def __init__(self, value):
        self.value = value
        self.kids = []

    def add(self, kid):
        self.kids.append(kid)
        return self

    def weigh(self, scale):
        return scale.of_node(self)


class Leaf(Node):
    def weigh(self, scale):
        return scale.of_leaf(self)


class Scale:
    def __init__(self):
        self.seen = 0

    def of_node(self, node):
        self.seen += 1
        total = node.value
        for kid in node.kids:
            total += kid.weigh(self)
        return total

    def of_leaf(self, leaf):
        return leaf.value * 2


class Command:
    def __init__(self, name):
        self.name = name

    def do_first(self, n):
        return self.name, n

    def do_second(self, n):
        return n, self.name


def flags(p: Point, names):
    for name in names:
        setattr(p, name, True)


options = Options()
print(options.describe())
for key, value in [("jobs", 4), ("ti" + "tle", None), ("ex" + "tra", 2.5)]:
    setattr(options, key, value)
print(options.describe(), options.extra)
print(options.apply({"jobs": "many"}).describe(), Options().describe())
setattr(options, "desc" + "ribe", lambda: "stored")
print(options.describe(), Options().describe())

p = Point()
flags(p, ["x", "la" + "ter"])
print(p, p.later, sorted(vars(p)))
q = Point(3, 4)
q.__dict__["y" * 1] = "text"
print(q.x, q.y)

tree = Node(1).add(Leaf(2)).add(Node(3).add(Leaf(4)))
scale = Scale()
print(tree.weigh(scale), scale.seen, hasattr(tree, "val" + "ue"), hasattr(scale, "val" + "ue"))

for which in ["first", "second", "third"]:
    f = getattr(Command("c"), "do_" + which, None)
    print(f(1) if f is not None else "none")
