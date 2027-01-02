# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""An item of a list of no known type is given an object, a list, None, a str, a tuple, a big int, by an index
from either end; an index outside it and one that is no int are CPython's errors; and len() of what has one."""


class Node:
    def __init__(self, k):
        self.k = k


def fill(xs, n):
    for i in range(n):
        xs[i] = Node(i)
    xs[-1] = "last"
    xs[0] = [1, 2]
    xs[1] = None
    xs[2] = 2 ** 80
    xs[3] = 1.5
    xs[4] = (1, 2)
    return len(xs)


def bad(xs):
    try:
        xs[99] = Node(0)
    except IndexError as e:
        print("IndexError:", e)
    try:
        xs[-99] = Node(0)
    except IndexError as e:
        print("IndexError:", e)
    try:
        xs["a"] = Node(0)
    except TypeError as e:
        print("TypeError:", e)


def tree(depth):
    # (a list of lists made bottom up, each stored into its place)
    if depth == 0:
        return [depth]
    kids = [None] * 3
    for i in range(3):
        kids[i] = tree(depth - 1)
    return kids


def count(t):
    n = 0
    for x in t:
        n += count(x) if isinstance(x, list) else 1
    return n


def main():
    xs = [None] * 8
    print(fill(xs, 8))
    print([x.k if isinstance(x, Node) else x for x in xs])
    bad(xs)
    t = (1, 2, 3)
    print(len(t), len(xs), len("abc"), len({1: 2}), len({1, 2}), len(b"ab"), len(range(5)), len([]), len(()))
    try:
        print(len(5))
    except TypeError as e:
        print("TypeError:", e)
    print(count(tree(5)), len(tree(2)))
    same = xs
    same[5] = xs
    print(same[5] is xs, len(same[5]))


main()
