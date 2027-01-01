# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A function that gives a value on some paths and reaches its end on another gives None there."""


def name(n):
    if n > 0:
        return "a" * n


def first(xs, want):
    for i, x in enumerate(xs):
        if x == want:
            return i


def early(n):
    if n == 0:
        return
    if n == 1:
        return "one"
    print("other", n)


class Node:
    def __init__(self, key, next):
        self.key = key
        self.next = next

    def find(self, key):
        at = self
        while at is not None:
            if at.key == key:
                return at
            at = at.next


class Reader:
    def __init__(self, text):
        self.text = text

    def number(self):
        try:
            return int(self.text)
        except ValueError:
            print("no number", self.text)

    def __bool__(self):
        return self.text != ""


def always(n):
    while 1:
        n += 1
        if n > 5:
            return n


print(name(2), name(0), name(1) is None)
print(first([3, 4, 5], 4), first([3, 4, 5], 9))
i = first(["a", "b"], "b")
if i is not None:
    print(i + 1)
print(early(0), early(1), early(2))
n = Node(1, Node(2, None))
m = n.find(2)
if m:
    print(m.key, m.next)
print(n.find(3))
print(Reader("12").number(), Reader("x").number())
print(always(2) + 1)
try:
    print(first([1], 2) + 1)
except TypeError as e:
    print(e)
