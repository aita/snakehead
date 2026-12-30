# SPDX-License-Identifier: MIT
"""Methods and functions without hints as values: held by a name, a field, a list or a dict, passed on, given to a builtin."""
import itertools
from functools import reduce


class Scale:
    def __init__(self, n):
        self.n = n

    def by(self, x):
        return x * self.n

    def even(self, x):
        return x % self.n == 0

    def both(self, a, b):
        return a * b + self.n


class Plain:
    def go(self, n):
        return n


class Double(Plain):
    def __init__(self, k):
        self.k = k

    def go(self, n):
        return n * self.k


def apply(g, v):
    return g(v)


def use(p):
    h = p.go
    return h(3)


def add(a, b):
    return a + b


def square(x):
    return x * x


f = Scale(2).by
print(f(1), apply(Scale(3).by, 5), list(map(Scale(4).by, [1, 2])))
print(use(Plain()), use(Double(2)))
print(sorted([3, 1, 2], key=Double(-1).go), max([1, -5], key=square), sorted([3, -4, 1], key=square))
print(reduce(add, [1, 2, 3]), reduce(Scale(1).both, [1, 2, 3], 2), list(filter(Scale(2).even, [1, 2, 3, 4])))
print(list(itertools.takewhile(Scale(1).even, [1, 2])), list(itertools.accumulate([1, 2, 3], add)))


class Bus:
    def __init__(self):
        self.listeners = []

    def on(self, listener):
        self.listeners.append(listener)

    def emit(self, text):
        for listener in self.listeners:
            listener(text)


class Log:
    def __init__(self, tag):
        self.tag = tag
        self.lines = []

    def write(self, line):
        self.lines.append(self.tag + line)


def show(line):
    print("shown", line)


bus = Bus()
log = Log("> ")
bus.on(log.write)
bus.on(show)
bus.emit("hi")
print(log.lines)

table = {"x": Double(2).go, "y": Double(3).go}
print(table["x"](4), table["y"](4))


class Button:
    def __init__(self, clicked=None):
        self.clicked = clicked
        self.hook = None

    def click(self, v):
        if self.clicked is not None:
            self.clicked(v)
        if self.hook is not None:
            self.hook(v)


def one(n):
    print("one", n)


def two(n):
    print("two", n)


b = Button(one)
b.click(1)
Button().click(2)
b.hook = two
b.click(3)


class Emitter:
    handlers = {}

    def on(self, name, f):
        self.handlers.setdefault(name, []).append(f)

    def emit(self, name, x):
        for f in self.handlers.get(name, []):
            f(x)


e = Emitter()
e.on("a", one)
e.on("a", lambda v: print("lambda", v))
e.emit("a", 1)
e.emit("b", 2)


def once(f=None):
    if f is None:
        return 0
    return f(1)


def inc(x):
    return x + 1


print(once(), once(inc))
