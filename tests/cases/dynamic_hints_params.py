# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Type parameters without a bound in dynamic code: the attributes and methods of their values, == and !=, and a class that names a generic
# class of the program as its base without type arguments.
from __future__ import annotations

from typing import Any, Callable


class Key:
    def __init__(self, v: int) -> None:
        self.number = v

    def compare_to(self, other: "Key") -> int:
        return (
            -1
            if self.number < other.number
            else (1 if self.number > other.number else 0)
        )


class Key2(Key):
    def compare_to(self, other: "Key") -> int:
        return -super().compare_to(other)


class Name:
    def __init__(self, s: str) -> None:
        self.text = s

    def compare_to(self, other: "Name") -> int:
        if self.text == other.text:
            return 0
        return -1 if self.text < other.text else 1


class Node[K, V]:
    def __init__(self, key: K, value: V) -> None:
        self.key = key
        self.value = value
        self.left: Node[K, V] | None = None
        self.right: Node[K, V] | None = None


class Tree[K, V]:
    def __init__(self) -> None:
        self.root: Node[K, V] | None = None

    def get(self, key: K) -> V | None:
        cur = self.root
        while cur is not None:
            c = key.compare_to(cur.key)
            if c == 0:
                return cur.value
            if c < 0:
                cur = cur.left
            else:
                cur = cur.right
        return None

    def put(self, key: K, value: V) -> None:
        if self.root is None:
            self.root = Node(key, value)
            return
        cur = self.root
        while True:
            c = key.compare_to(cur.key)
            if c == 0:
                cur.value = value
                return
            if c < 0:
                if cur.left is None:
                    cur.left = Node(key, value)
                    return
                cur = cur.left
            else:
                if cur.right is None:
                    cur.right = Node(key, value)
                    return
                cur = cur.right

    def first(self):
        return self.root.key


t: Tree[Key, str] = Tree()
for i in (5, 3, 8, 1, 4, 9, 5):
    t.put(Key(i) if i != 4 else Key2(i), f"n{i}")
print([t.get(Key(i)) for i in range(10)], t.first().number)
u: Tree[Name, float] = Tree()
for s in "the quick brown fox jumps".split():
    u.put(Name(s), len(s) / 2)
print(u.get(Name("fox")), u.get(Name("dog")), u.first().text)


class P:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, P):
            return NotImplemented
        if other.x == 99:
            raise ValueError("99")
        return self.x == other.x


class Q:
    pass


class Bag[T]:
    def __init__(self) -> None:
        self.items: list[T] = []

    def has(self, x: T) -> bool:
        for y in self.items:
            if y == x:
                return True
        return False

    def lacks(self, x: T) -> bool:
        return all(map(lambda y: y != x, self.items))

    def add(self, x: T) -> None:
        if not self.has(x):
            self.items.append(x)


a: Bag[int] = Bag()
b: Bag[float] = Bag()
c: Bag[str] = Bag()
d: Bag[P] = Bag()
e: Bag[Q] = Bag()
f: Bag[tuple[int, str]] = Bag()
nan = float("nan")
q = Q()
for i in range(6):
    a.add(i % 3)
    b.add(nan if i % 2 else 1.5)
    c.add("x" * (i % 2))
    d.add(P(i % 2))
    e.add(q if i % 2 else Q())
    f.add((i % 2, "a"))
print(
    len(a.items), len(b.items), len(c.items), len(d.items), len(e.items), len(f.items)
)
print(a.lacks(7), a.lacks(1), d.lacks(P(1)), e.lacks(q))
try:
    d.add(P(99))
except ValueError as x:
    print("ValueError", x)


class Set[T]:
    def __init__(self, n: int = 4):
        self.items: list[T] = []

    def has_some(self, fn: Callable[[T], bool]) -> bool:
        for x in self.items:
            if fn(x):
                return True
        return False

    def add(self, x: T) -> None:
        if not self.contains(x):
            self.items.append(x)

    def contains(self, x: T) -> bool:
        return self.has_some(lambda it: it == x)


class IdSet(Set):
    def contains(self, x: Any) -> bool:
        return self.has_some(lambda it: it is x)


class PP:
    def __init__(self, v: int) -> None:
        self.v = v

    def __eq__(self, o: object) -> bool:
        return isinstance(o, PP) and o.v == self.v


same: Set[PP] = Set()
very: IdSet[PP] = IdSet()
one = PP(1)
for it in (one, PP(1), one, PP(2)):
    same.add(it)
    very.add(it)
print(len(same.items), len(very.items), isinstance(very, Set))
