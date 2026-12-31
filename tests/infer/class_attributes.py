# SPDX-License-Identifier: MIT
"""Attributes that a class's body begins empty or None: typed by what the program puts into them, the class's one and those that
objects have of their own over it."""
from collections import defaultdict


class Registry:
    handlers = {}
    order = []
    numbers = set()
    names = defaultdict(list)

    @classmethod
    def add(cls, name, n):
        cls.handlers[name] = n
        cls.order.append(name)
        cls.numbers.add(n)
        cls.names[n].append(name)


Registry.add("a", 1)
Registry.add("b", 2)
print(Registry.handlers, Registry.order, Registry.numbers, Registry.names)


class Later(Registry):
    order = []


Later.order.append("q")
print(Later.order, Registry.order)


class Shared:
    items = []

    def add(self, x):
        self.items.append(x)


a = Shared()
a.add(1)
print(Shared.items, a.items)


class Own:
    items = []
    best = None

    def reset(self):
        self.items = []

    def put(self, v):
        self.items.append(v)
        if self.best is None or v > self.best:
            self.best = v


o = Own()
o.put(1)
o.reset()
o.put(2)
print(o.items, Own.items, o.best, Own.best)
