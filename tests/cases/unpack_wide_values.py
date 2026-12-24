# SPDX-License-Identifier: MIT
"""Tuples of an object and large value structs unpacked, wider than the slot the shadow stack has for one."""

from dataclasses import dataclass


@dataclass(frozen=True)
class Four:
    a: float
    b: float
    c: float
    d: float


@dataclass(frozen=True)
class Nine:
    a: float
    b: float
    c: float
    d: float
    e: float
    f: float
    g: float
    h: float
    i: float


@dataclass(frozen=True)
class Pair:
    p: Nine
    q: Four


class Node:
    def __init__(self, n: int) -> None:
        self.n = n


NINE = Nine(1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0)
FOUR = Four(1.0, 2.0, 3.0, 4.0)


def make(n: int) -> tuple[Node, Nine]:
    return Node(n), NINE


def nested(n: int) -> tuple[Node, tuple[Node, Pair]]:
    return Node(n), (Node(n + 1), Pair(NINE, FOUR))


def main() -> None:
    node = Node(1)
    a, b = node, NINE
    c = Node(2)
    print(a.n, b.i, c.n)
    d, e = make(3)
    f = [Node(i) for i in range(3)]
    print(d.n, e.h, len(f))
    g, (h, i) = nested(4)
    j = Node(6)
    print(g.n, h.n, i.p.c, i.q.d, j.n)
    pairs = [(Node(7), NINE), (Node(8), NINE)]
    for k, (m, n) in enumerate(pairs):
        o = Node(k)
        print(k, m.n, n.a, o.n)
    q = {1: (Node(9), Pair(NINE, FOUR))}
    for r, (s, t) in q.items():
        u = Node(r)
        print(r, s.n, t.p.b, u.n)
    v, w, x, y = Node(1), FOUR, FOUR, "s" + str(c.n)
    z = Node(2)
    print(v.n, w.a, x.b, y, z.n)
    print([(m.n, n.i, Node(5).n) for m, n in pairs])
    whole = (Node(3), NINE)
    held = Node(4)
    print(whole[0].n, whole[1].b, held.n)


main()
