# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What @dataclass generates, on objects held as Anys: the repr, ==, the hash of a dict
# key and a set element; and the repr of an object whose class has none.
from dataclasses import dataclass, field


@dataclass(unsafe_hash=True)
class A:
    x: int = 0
    y: str = "y"


@dataclass
class Node:
    value: int
    note: str = field(default="n", repr=False, compare=False)
    next: object = None


@dataclass(eq=False)
class Same:
    x: int = 0


@dataclass(repr=False, unsafe_hash=True)
class Own:
    x: int = 0

    def __repr__(self):
        return f"<own {self.x}>"


class Sub(A):
    pass


class Plain:
    pass


def show(a, b):
    print(a, [a], (a, 1), {"k": a}, repr(a), str(b), f"{a} {b!r}")
    print(a == b, a != b, [a] == [b], (a,) == (b,))


def hashed(a, b, c):
    s = set()
    s.add(a)
    print(a in s, b in s, c in s, len(s), hash(a) == hash(b))
    s.add(b)
    d = {a: 1}
    d[b] = 2
    d[c] = 3
    print(len(s), len(d), d[a], d[c], d)
    try:
        s.remove(c)
    except KeyError as e:
        print("missing", e, repr(e))


def refused(a, b):
    try:
        print({a: 1})
    except TypeError as e:
        print(type(e).__name__)
    try:
        print(a < b)
    except TypeError as e:
        print(e)


def others(loop, s, t, p):
    loop.next = loop
    print([loop])
    print(s == t, s == s, "Same object at" in repr(s))
    print("Plain object at" in repr(p), p == p)


def main():
    show(A(1), A(1))
    show(A(1), A(2, "z"))
    show(A(1), Sub(1))
    show(Node(1, "p"), Node(1, "q"))
    show(Node(1, next=Node(2)), Node(1, next=Node(3)))
    show(Own(4), Own(4))
    hashed(A(2), A(2), A(3))
    hashed(Own(2), Own(2), Own(3))
    refused(Node(1), Node(2))
    others(Node(1), Same(1), Same(1), Plain())


main()
