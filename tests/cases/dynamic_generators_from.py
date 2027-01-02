# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""yield from, a generator's return value and generators that call themselves, without hints."""
def g(n):
    yield n
    yield n + 1


def h():
    yield from g(1)
    yield from [5, 6]


def total():
    t = 0
    for x in h():
        t += x
    return t


def count(n):
    for i in range(n):
        yield i
    return "done " + str(n)


def outer():
    r = yield from count(2)
    print(r)
    s = yield from count(1)
    print(s)


def walk(tree):
    if tree is None:
        return
    left, v, right = tree
    yield from walk(left)
    yield v
    yield from walk(right)


class Node:
    def __init__(self, v, kids):
        self.v = v
        self.kids = kids

    def __iter__(self):
        yield self.v
        for k in self.kids:
            yield from k


def words(s):
    yield from s
    yield from ("x", "yz")


print(total(), list(h()))
for x in outer():
    print(x)
print(list(Node(1, [Node(2, []), Node(3, [Node(4, [])])])))
print(list(words("abc")))
print(list(walk(((None, 1, None), 2, None))))


class Tree:
    def __init__(self, v, left=None, right=None):
        self.v = v
        self.left = left
        self.right = right

    def walk(self):
        if self.left:
            yield from self.left.walk()
        yield self.v
        if self.right:
            yield from self.right.walk()


def down(n):
    if n > 0:
        yield n
        yield from down(n - 1)


def digits(n):
    if n >= 10:
        for d in digits(n // 10):
            yield d
    yield n % 10


print(list(Tree(2, Tree(1), Tree(3)).walk()))
print(list(down(3)), list(digits(1203)))
