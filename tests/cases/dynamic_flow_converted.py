# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Values that come out of dynamic code and go to names that were seen with one type: ints and bools and floats stay what
they are, an object stays the same object, and None is None."""


class Node:
    def __init__(self, key, value):
        self.key = key
        self.value = value
        self.next = None


class Leaf(Node):
    def weight(self):
        return self.value * 2


NO_NODE = None


class Queue:
    def __init__(self, first, state):
        self.first = first
        self.state = state

    def add(self, node):
        node.next = NO_NODE
        if NO_NODE == self.first:
            self.first = node
            return node
        at = self.first
        while at.next is not NO_NODE:
            at = at.next
        at.next = node
        return self.first


class Even:
    """Its __eq__ is asked, with None too."""

    def __init__(self, n):
        self.n = n

    def __eq__(self, other):
        return other is None and self.n % 2 == 0


def idle(state, work):
    return start(state, work)


def start(state, work):
    return Queue(work, state)


def pick(n):
    return {0: 1, 1: True, 2: 1.5, 3: "s", 4: None}[n]


def scale(x):
    return x * 2


def chain(items):
    head = None
    for i, x in enumerate(items):
        node = Leaf(i, x) if i % 2 else Node(i, x)
        node.next = head
        head = node
    return head


def first_of(n):
    return Node(n, n) if n else NO_NODE


def three():
    return 3


def with_default(d, k=three()):
    return held_in(d)["count"], k


def held_in(d):
    return d


def total(node):
    n = 0
    while node is not None:
        n += node.key
        node = node.next
    return n


def main():
    for i in range(4):
        print(repr(scale(pick(i))), type(pick(i)).__name__)
    head = chain([3, 4, 5])
    held = {"head": head, "count": 3, "flag": True, "rate": 0.5}
    back = held["head"]
    back.value = "changed"
    print(head.value, back is head, total(back), total(held["head"].next))
    count, flag, rate = held["count"], held["flag"], held["rate"]
    print(with_default(held), with_default(held, 4))
    print(repr(count + 1), repr(flag), repr(rate), repr(count * rate))
    held["count"] = 2.0
    print(repr(held["count"] + 1), head.next.weight(), total(None))
    print(Even(1) == NO_NODE, Even(2) == NO_NODE, NO_NODE == Even(4), Even(2) != NO_NODE, first_of(3) == NO_NODE)
    a = idle(1, NO_NODE)
    b = start(True, Leaf(7, 8))
    first = Node(1, 2)
    print(a.first, a.add(first) is first, a.add(Leaf(2, 3)) is first, total(a.first))
    print(b.first.weight(), type(b.state).__name__, a.state, b.add(first) is b.first, total(b.first))


main()
