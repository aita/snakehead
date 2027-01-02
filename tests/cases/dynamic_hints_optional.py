# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Hints in dynamic code that a `T | None` meets: given where a hint says T (None is found as the program runs), [None] * n where a list or
# None is expected, a local that is a T first and None later.


class P:
    def __init__(self, n: int):
        self.n = n


def pick(i: int) -> P | None:
    return P(i) if i > 0 else None


def show(p: P) -> int:
    return p.n


def num(i: int) -> int | None:
    return i if i > 0 else None


def inc(i: int) -> int:
    return i + 1


print(show(pick(3)), inc(num(2)))
try:
    print(show(pick(0)))
except (TypeError, AttributeError) as e:
    print("raised")
try:
    print(inc(num(0)))
except TypeError as e:
    print("raised")


class Vector[T]:
    def __init__(self, size: int = 0):
        self.items: list[T | None] | None = None if size == 0 else [None] * size
        self.pairs: list[int | None] = [None] * size * 2

    def at(self, i: int) -> T | None:
        return self.items[i]

    def put(self, i: int, x: T) -> None:
        if self.items is None:
            self.items = [None] * max(i + 1, 4)
        self.items[i] = x


v: Vector[int] = Vector(3)
v.put(2, 7)
w: Vector[str] = Vector()
w.put(1, "x")
print(v.items, v.at(1), v.at(2), v.pairs, w.items, w.pairs)


class Node:
    def __init__(self, v: int) -> None:
        self.v = v
        self.left: Node | None = None

    def succ(self) -> "Node | None":
        return self.left


def go(z: Node, c: bool) -> int:
    if c:
        y = z
    else:
        y = z.succ()
    if y is None:
        return -1
    return y.v


n = Node(1)
print(go(n, True), go(n, False))
n.left = Node(5)
print(go(n, True), go(n, False))


class GNode[K]:
    def __init__(self, v: K) -> None:
        self.v = v
        self.left: GNode[K] | None = None

    def succ(self) -> "GNode[K] | None":
        return self.left


class Walk[K]:
    def go(self, z: GNode[K], c: bool) -> K | None:
        if c:
            y = z
        else:
            y = z.succ()
        if y is None:
            return None
        return y.v


m = GNode(1)
walk: Walk[int] = Walk()
print(walk.go(m, True), walk.go(m, False))
m.left = GNode(5)
print(walk.go(m, True), walk.go(m, False))


class Link[K, V]:
    def __init__(self, key: K, value: V) -> None:
        self.key = key
        self.value = value
        self.left: Link[K, V] | None = None
        self.parent: Link[K, V] | None = None


class Tree[K, V]:
    def __init__(self) -> None:
        self.root: Link[K, V] | None = None

    def rotate(self, x: Link[K, V]):
        return x.key

    def go(self, k: K, v: V) -> K:
        n = Link(k, v)
        n.left = Link(k, v)
        n.left.parent = n
        x = n.left
        return self.rotate(x.parent)


t: Tree[int, str] = Tree()
print(t.go(3, "a"))
