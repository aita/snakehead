# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""`is` of objects says nothing of the program's tuples, which keep their types; one of tuples does."""
import json


class Node:
    def __init__(self, n):
        self.n = n
        self.next = None


def same(a, b):
    return a is b


def pair(n):
    return (n, str(n), b"x" * n)


def first(p, extra):
    if extra is not None:
        return extra
    return p[0] + len(p[1]) + len(p[2])


x = Node(1)
y = Node(2)
x.next = y
print(same(x, y), same(x.next, y))
held = json.loads('{"a": 1}')
held["p"] = pair(3)
print(held["p"], first(pair(2), None), first(pair(2), held["a"]))
held["q"] = held["p"]
print(held["p"] == held["q"], repr(held["q"]))


def sides(n):
    return (n, bytearray(n))


s = sides(2)
held["s"] = s
s[1][0] = 7
held["s"][1].append(9)
print(s, held["s"], len(s[1]))
