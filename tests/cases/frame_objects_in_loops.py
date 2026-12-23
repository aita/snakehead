# SPDX-License-Identifier: MIT
# Objects that nearly live in their function's frame: aliases, a loop left early, an exception in
# the middle, closures, generators suspended together, recursion.
from collections.abc import Callable, Iterator
from dataclasses import dataclass


class Node:
    def __init__(self, n: int, next: "Node | None" = None) -> None:
        self.n = n
        self.next = next
        self.tags: list[int] = [n]

    def me(self) -> "Node":
        return self

    def other(self, o: "Node") -> "Node":
        return o if o.n > self.n else self

    def bump(self) -> int:
        self.n += 1
        return self.n


class Keeper:
    def __init__(self) -> None:
        self.last: Node | None = None
        self.all: list[Node] = []

    def keep(self, n: Node) -> int:
        self.last = n
        return n.n


def ident(n: Node) -> Node:
    m = n
    return m


def pick(a: Node, b: Node, k: int) -> Node:
    r = a
    for i in range(k):
        r = b if i % 2 else a
    return r


def f1() -> int:
    a = ident(Node(1))
    b = Node(2)
    c = pick(a, b, 2)
    d = Node(3).me()
    e = Node(4).other(Node(5))
    return a.n * 10000 + b.n * 1000 + c.n * 100 + d.n * 10 + e.n


def f2(k: int) -> list[int]:
    out: list[int] = []
    prev: Node | None = None
    for i in range(k):
        cur = Node(i, prev)
        if cur.next is not None:
            out.append(cur.next.n)
        prev = cur
    while prev is not None:
        out.append(prev.n)
        prev = prev.next
    return out


def f3(k: int) -> list[int]:
    out: list[int] = []
    best = Node(-1)
    for i in range(k):
        c = Node(i * 7 % 5)
        if c.n > best.n:
            best = c
        out.append(best.n)
    return out


def f4(k: int) -> list[int]:
    out: list[int] = []
    c = Node(100)
    for i in range(k):
        old = c.n
        c = Node(old + 1)
        out.append(c.n)
        if i == 3:
            break
        c.bump()
    out.append(c.n)
    return out


def f5(k: int) -> list[int]:
    out: list[int] = []
    c = Node(0)
    for i in range(k):
        try:
            c = Node(10 // (i - 2))
        except ZeroDivisionError:
            out.append(c.n + 1000)
        out.append(c.n)
    return out


def bumper(c: Node) -> Callable[[], int]:
    return lambda: c.bump()


def f6(k: int) -> list[int]:
    fs: list[Callable[[], int]] = []
    for i in range(k):
        c = Node(i)
        fs.append(bumper(c))
    for i in range(k):
        d = Node(i + 50)

        fs.append(d.bump)
    return [f() for f in fs] + [f() for f in fs]


def f7(k: int) -> int:
    kp = Keeper()
    t = 0
    for i in range(k):
        n = Node(i)
        t += kp.keep(n)
        if kp.last is not None:
            t += kp.last.n
    assert kp.last is not None
    return t * 100 + kp.last.n


def f8(k: int) -> Iterator[int]:
    c = Node(k)
    for i in range(k):
        d = Node(i)
        got = d.bump() + c.bump()
        yield got
        yield d.n + c.n


def f9(k: int, depth: int) -> int:
    a = Node(k)
    if depth == 0:
        return a.n
    b = Node(f9(k + 1, depth - 1))
    return a.n * 3 + b.n + a.bump()


@dataclass
class P:
    x: int
    y: int

    def add(self, o: "P") -> "P":
        return P(self.x + o.x, self.y + o.y)

    def swap(self) -> "P":
        self.x, self.y = self.y, self.x
        return self


def f10(k: int) -> str:
    p = P(0, 1)
    for i in range(k):
        q = P(i, i + 1)
        p = p.add(q)
        r = q.swap()
        p = p.add(r)
        q = P(q.y, r.x)
        p = q if i == 2 else p
    a = P(1, 2)
    b = a
    b.x = 9
    c = P(1, 2) if k > 100 else a
    c.y = 7
    return f"{p} {a} {b == P(9, 7)} {P(3, 4)} {P(1, 2) == P(1, 2)} {a is b}"


def f11(k: int) -> list[int]:
    out: list[int] = []
    for i in range(k):
        a = Node(i)
        b = a
        a = Node(i + 10)
        out.append(a.n * 100 + b.n)
        for j in range(2):
            b = Node(j + a.n)
            a.tags = b.tags
        out.append(sum(a.tags))
    return out


def f12(k: int) -> list[int]:
    out: list[int] = []
    n: Node | None = None
    i = 0
    while True:
        if n is not None and n.n % 4 == 3:
            out.append(n.n)
            break
        n = Node(i)
        i += 1
        if i > k:
            return out
        out.append(i - 1)
    return out


def f13(k: int) -> int:
    c = Node(0)
    for i in range(k):
        c = Node(c.n + i)
    e = Node(1, Node(2, Node(3)))
    assert e.next is not None and e.next.next is not None
    return c.n * 100 + e.next.next.n


def f14(k: int) -> list[int]:
    out: list[int] = []
    n = Node(5)
    for i in range(k):
        for j in range(3):
            n = Node(i * j)
            if j == 1:
                continue
            out.append(n.n)
        out.append(n.n + 1)
    return out


def f15(k: int) -> list[int]:
    c = Node(1)
    d = c
    out: list[int] = []
    for i in range(k):
        t = Node(d.n + i)
        d, c = t, d
        out.append(d.n * 100 + c.n)
    return out


class Ctx:
    def __init__(self, n: Node) -> None:
        self.n = n

    def __enter__(self) -> Node:
        return self.n

    def __exit__(self, a: object, b: object, c: object) -> bool:
        self.n.bump()
        return True


def f16(k: int) -> list[int]:
    out: list[int] = []
    m = Node(77)
    for i in range(k):
        with Ctx(Node(i)) as n:
            m = n
            out.append(n.n)
            out.append(10 // (i - 1))
        out.append(m.n)
    return out


def main() -> None:
    print(f1(), f2(4), f3(9), f4(6), f5(5), f6(3), f7(4))
    print(list(f8(3)), f9(1, 5), f10(4), f11(3), f12(9), f12(2), f13(5), f14(3), f15(5), f16(3))
    g = f8(4)
    h = f8(4)
    print(next(g), next(h), next(g), next(h), next(g), f9(1, 3), next(h), list(g), list(h))


main()
