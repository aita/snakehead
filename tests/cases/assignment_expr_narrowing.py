# SPDX-License-Identifier: MIT
"""What a test of an assignment expression tells of its name."""

from __future__ import annotations


class Node:
    def __init__(self, v: int, nxt: Node | None = None) -> None:
        self.v = v
        self.next = nxt


class Bag:
    def __init__(self, n: int) -> None:
        self.n = n

    def __bool__(self) -> bool:
        print("bool", self.n)
        return self.n > 0


def find(k: int) -> Node | None:
    print("find", k)
    return Node(k, Node(k + 1)) if k > 0 else None


def bag(k: int) -> Bag | None:
    print("bag", k)
    return Bag(k) if k >= 0 else None


def val(k: int) -> int | str | None:
    return None if k == 0 else k if k > 0 else "s" * -k


def walk(node: Node | None) -> int:
    total = 0
    if node is None:
        return -1
    total += node.v
    while (node := node.next) is not None:
        total += node.v
    return total


def main() -> None:
    if (m := find(2)) is not None:
        print(m.v)
    if (m := find(0)) is None:
        print("none", m is None)
    if m := find(3):
        print(m is None)
    if (m := find(1)) is not None and (n := m.next) is not None and n.v > 1:
        print(m.v, n.v)
    if (m := find(1)) is None or m.v == 1:
        print("or")
    print(m.v if (m := find(4)) is not None else 0)
    for k in (-1, 0, 1):
        if b := bag(k):
            print("true", b.n)
        else:
            print("false")
    for k in (-2, 0, 5):
        if isinstance(x := val(k), int):
            print("int", x + 1)
        elif x is not None:
            print("str", x + "!")
        if isinstance((y := val(k)), (int, str)):
            print(y)
        if (z := val(k)) is None:
            print("None")
    print(walk(Node(1, Node(2, Node(3)))), walk(None))
    q = 4
    while (r := q % 3) != 0:
        print(q, r)
        q += 1
    print(q, r)
    while (node := find(q)) is not None:
        q -= 3
        if node.v == 0:
            break
    print(q, node is None)
    if (c := len("abc")) in (1, 3):
        print("in", c)
    w: int | None = None
    print((w := 5) + 1, w)
    if w is not None:
        print((w := None) is None, w is None)


if __name__ == "__main__":
    main()
