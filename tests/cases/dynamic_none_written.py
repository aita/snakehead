# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A None that is written where a hint of dynamic code says another type: defaults, arguments, fields, keyword arguments.
from __future__ import annotations
from typing import Callable


class P:
    def __init__(self, n: int) -> None:
        self.n = n


def num(i: int) -> int | None:
    return i if i > 0 else None


def tried(f: Callable[[], object]) -> None:
    try:
        print("gives", f())
    except (TypeError, AttributeError) as e:
        print(type(e).__name__, e)


class Node:
    def __init__(self, v: int = None, next: Node = None, name: str = None) -> None:
        self.v = v
        self.next = next
        self.name: str = None
        self.kids: list[Node] = None
        self.f: Callable[[int], int] = None

    def set(self, p: Node) -> None:
        self.next = p

    @staticmethod
    def make(k: float = None, *, flag: bool = None) -> Node:
        print(k, flag)
        return None


def f(p: P = None, n: int = None, s: str = "a") -> bool:
    print(p is None, n, s)
    return p is None


def g(p: P) -> int:
    return p.n


def many(*ps: P, **kw: int) -> int:
    print(kw)
    return len([p for p in ps if p is None])


n = Node()
print(n.v, n.next, n.name, n.kids, n.f is None)
n.set(Node(1))
n.set(None)
n.next = Node(2)
n.next = None
n.kids = [Node(3), None]
print(n.next, len(n.kids), n.kids[1])
tried(lambda: n.v + 1)
tried(lambda: n.f(1))
tried(lambda: len(n.name))
tried(lambda: f())
tried(lambda: f(None, None, None))
tried(lambda: f(P(1), s=None))
tried(lambda: g(None))
tried(lambda: many(None, P(1), None, a=None))
tried(lambda: Node.make())
tried(lambda: Node.make(None, flag=None))
