# SPDX-License-Identifier: MIT
"""Container classes of the program's own, used with several types of items, and callbacks given to them; an
abstract class with subclasses, objects of two strengths, an Enum. Without hints (tests/flow_test.py)."""
from enum import Enum


class Vector:
    def __init__(self):
        self.items = []

    def append(self, item):
        self.items.append(item)

    def at(self, i):
        if i >= len(self.items):
            return None
        return self.items[i]

    def for_each(self, fn):
        for item in self.items:
            fn(item)

    def has_some(self, fn):
        for item in self.items:
            if fn(item):
                return True
        return False

    def first_by(self, key):
        best = None
        for item in self.items:
            if best is None or key(item) < key(best):
                best = item
        return best

    def size(self):
        return len(self.items)


class Table:
    def __init__(self):
        self.entries = {}

    def at_put(self, key, value):
        self.entries[key] = value

    def at(self, key):
        return self.entries.get(key)

    def keys(self):
        v = Vector()
        for k in self.entries:
            v.append(k)
        return v


class Direction(Enum):
    FORWARD = 1
    BACKWARD = 2


class Strength:
    def __init__(self, value, name):
        self.value = value
        self.name = name

    def stronger(self, other):
        return self.value < other.value


REQUIRED = Strength(0, "required")
WEAK = Strength(4, "weak")


class Variable:
    def __init__(self, value):
        self.value = value
        self.constraints = Vector()
        self.determined_by = None
        self.walk = WEAK

    def add(self, c):
        self.constraints.append(c)


class Constraint:
    def __init__(self, strength):
        self.strength = strength

    def execute(self):
        raise NotImplementedError

    def is_input(self):
        return False

    def output(self):
        raise NotImplementedError


class Stay(Constraint):
    def __init__(self, v, strength):
        super().__init__(strength)
        self.v = v
        v.add(self)

    def execute(self):
        pass

    def output(self):
        return self.v


class Scale(Constraint):
    def __init__(self, src, dest, factor, strength):
        super().__init__(strength)
        self.src = src
        self.dest = dest
        self.factor = factor
        self.direction = Direction.FORWARD
        src.add(self)
        dest.add(self)

    def execute(self):
        if self.direction is Direction.FORWARD:
            self.dest.value = self.src.value * self.factor
        else:
            self.src.value = self.dest.value // self.factor
        self.output().determined_by = self

    def is_input(self):
        return True

    def output(self):
        return self.dest if self.direction is Direction.FORWARD else self.src


def main():
    a = Variable(3)
    b = Variable(0)
    plan = Vector()
    plan.append(Stay(a, WEAK))
    plan.append(Scale(a, b, 7, REQUIRED))
    plan.for_each(lambda c: c.execute())
    print(b.value, b.determined_by is not None, plan.has_some(lambda c: c.is_input()))
    strongest = plan.first_by(lambda c: c.strength.value)
    if strongest is not None:
        print(strongest.strength.name, strongest.strength.stronger(WEAK), strongest.output().value)
    names = Table()
    names.at_put("a", a)
    names.at_put("b", b)
    sizes = Vector()
    names.keys().for_each(lambda k: sizes.append(len(k)))
    found = names.at("b")
    print(sizes.size(), sizes.at(0), sizes.at(9), names.at("c") is None, found.value if found is not None else -1)
    numbers = Vector()
    for n in [5, 3, 8]:
        numbers.append(n)
    print(numbers.first_by(lambda n: -n), a.constraints.size(), a.walk.name)


main()
