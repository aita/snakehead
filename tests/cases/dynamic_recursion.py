# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""Recursion that goes through a value of no known type: a function in a list, a method, an operator, a property,
a key function, a generator, a class. Each function on the way is on a cycle of calls: its entry looks for an
interrupt, and too deep a call is a RecursionError."""


def even(fs, n):
    if n == 0:
        return "even"
    return "" + pick(fs, n - 1)


def odd(fs, n):
    if n == 0:
        return "odd"
    return "" + pick(fs, n - 1)


def pick(fs, n):
    return fs[n % 2](fs, n)


class Node:
    def __init__(self, n):
        self.n = n

    def down(self, to):
        if self.n == 0:
            return 0
        return to.up(Node(self.n - 1)) + 1

    def up(self, to):
        return to.down(self)

    def __add__(self, other):
        if self.n == 0:
            return other
        return Node(self.n - 1) + (other + 1)

    @property
    def depth(self):
        if self.n == 0:
            return 0
        below = [Node(self.n - 1)]
        return below[0].depth + 1

    def __lt__(self, other):
        if self.n == 0 or other.n == 0:
            return self.n < other.n
        return Node(self.n - 1) < Node(other.n - 1)


def by_key(xs, n):
    if n == 0:
        return 0
    return sorted(xs, key=lambda x: by_key(xs[:1], n - 1))[0]


def walk(n):
    if n > 0:
        for x in walk(n - 1):
            yield x
    yield n


def make(kinds, n):
    if n == 0:
        return []
    return [kinds[0](kinds, n)]


class Made:
    def __init__(self, kinds, n):
        self.below = make(kinds, n - 1)


def alone(x):
    return x.n + 1


def deep(name, f):
    try:
        f()
        print(name, "ends")
    except RecursionError as e:
        print(name, "RecursionError", e)


def main():
    fs = [even, odd]
    print(pick(fs, 10), pick(fs, 101))
    a = Node(20)
    print(a.down(a), (a + 1), a.depth, a < Node(21), alone(a))
    print(by_key([3, 1, 2], 5), list(walk(5)), len(make([Made], 7)))
    deep("pick", lambda: pick(fs, 100000))
    b = Node(100000)
    deep("down", lambda: b.down(b))
    deep("add", lambda: b + 1)
    deep("depth", lambda: b.depth)
    deep("lt", lambda: b < b)
    deep("key", lambda: by_key([3, 1, 2], 100000))
    deep("make", lambda: make([Made], 100000))


main()
