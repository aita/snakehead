# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The flow of types: a field and a result that hold an object or None, whatever the order in which the program
stores them; a module variable set by a function."""


class Node:
    def __init__(self, value):
        self.value = value
        self.next = None
        self.owner = None

    def last(self):
        node = self
        while node.next is not None:
            node = node.next
        return node


class Owner:
    def __init__(self, name):
        self.name = name
        self.first = None

    def add(self, value):
        node = Node(value)
        node.owner = self
        if self.first is None:
            self.first = node
        else:
            self.first.last().next = node
        return node

    def find(self, value):
        node = self.first
        while node is not None:
            if node.value == value:
                return node
            node = node.next
        return None


latest = None


def note(node):
    global latest
    latest = node


def main():
    o = Owner("o")
    print(o.find(1) is None)
    for v in [3, 1, 2]:
        note(o.add(v))
    found = o.find(1)
    if found is not None and found.owner is not None:
        print(found.value, found.owner.name, found.next is not None)
    print(o.find(7) is None, latest is not None)
    if latest is not None:
        print(latest.value, latest.last().value)


main()
