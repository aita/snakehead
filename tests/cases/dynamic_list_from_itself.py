# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A list whose items' type comes from the list itself: what is appended reads it.
from dataclasses import dataclass


@dataclass
class Widget:
    number: int
    before: list[int]
    parts: list["Widget"]


def widgets(n):
    made = []
    for i in range(n):
        before = [w.number for w in made]
        made.append(Widget(i, before, [w for w in made if w.number % 2]))
    return made


class Node:
    def __init__(self, name, seen):
        self.name = name
        self.seen = seen


class Leaf(Node):
    pass


def nodes(n):
    made = []
    for i in range(n):
        made.append(Node(i, [x.name for x in made]))
    made.append(Leaf(n, []))
    return made


class Counter:
    def __init__(self):
        self.items = []

    def step(self):
        self.items.append(self.items[-1] + 1 if self.items else 0)


def ints(n):
    xs = []
    for _ in range(n):
        xs.append(xs[-1] + 1 if xs else 0)
    return xs


# an int stays one beside floats
def numbers(n):
    xs = []
    for _ in range(n):
        xs.append(xs[-1] * 1.5 if xs else 2)
    xs.append(4)
    return xs


def halves(n):
    xs = []
    for _ in range(n):
        xs.append(xs[-1] / 2 if xs else 8.0)
    xs.append(4)
    return xs


# the type that is assumed first is not all of it
def later(n):
    xs = []
    for _ in range(n):
        xs.append(xs[-1] - 1 if xs else 0)
    xs.append(2.5)
    xs.append("end")
    return xs


def flags(n):
    xs = []
    for _ in range(n):
        xs.append(not xs[-1] if xs else True)
    xs.append(3)
    return xs


def reached(n):
    seen = set()
    for _ in range(n):
        seen.add(max(seen) + 2 if seen else 1)
    return sorted(seen)


def texts(n):
    out = []
    for _ in range(n):
        out.append(out[-1] + "b" if out else "a")
    return out


for w in widgets(4):
    print(w.number, w.before, [p.number for p in w.parts])
for x in nodes(3):
    print(type(x).__name__, x.name, x.seen)
c = Counter()
for _ in range(3):
    c.step()
print(c.items, ints(4), numbers(3), halves(3))
print(later(3), flags(3), reached(3), texts(3))
