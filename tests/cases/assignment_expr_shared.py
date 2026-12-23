# SPDX-License-Identifier: MIT
"""Assignment expressions of names that functions share, in loops and in long chains."""

from __future__ import annotations

from collections.abc import Callable, Iterator


class Node:
    def __init__(self, v: int, nxt: Node | None = None) -> None:
        self.v = v
        self.next = nxt

    @property
    def twice(self) -> int:
        return self.v * 2


cur: Node | None = None
count: int = 0


def make(k: int) -> Node | None:
    global count
    count += 1
    return Node(k, Node(k * 10)) if k else None


def use_global(k: int) -> int:
    global cur
    if (cur := make(k)) is not None and (n := cur.next) is not None:
        return cur.v + n.v + cur.twice
    if (cur := make(k + 1)) is None:
        return -1
    return cur.v


def cells(k: int) -> Callable[[], int]:
    seen: Node | None = None

    def step() -> int:
        nonlocal seen, k
        if (seen := make(k)) is None:
            return 0
        k -= 1
        return seen.v + (seen.next.v if seen.next is not None else 0)

    print(step(), seen is None, k)
    return step


def chain(node: Node | None) -> Iterator[int]:
    while node is not None and (v := node.v) < 100:
        yield v
        node = node.next
    last = Node(5)
    items = [Node(i) for i in range(3)]
    yield sum((last := it).v for it in items)
    yield last.v if (last := items[0]).v == 0 else 9


def deep(n: Node | None) -> int:
    total = 0
    if n is not None and n.next is not None:
        total += n.next.v
        while (n := n.next) is not None:
            total += n.v
    return total


def strings(words: list[str]) -> str:
    out = ""
    for w in words:
        out += (t := w + "!") + t
        if len(out := out + "-") > 12:
            out = (keep := out)[1:] + keep
            break
    return out


def big(n: int) -> int:
    x = 1
    while (x := x * 7) < 10**30:
        n -= 1
    y = x
    y += (x := y + 1)
    return y - x + n


def bounds(xs: list[int]) -> int:
    t = 0
    for i in range(len(xs)):
        t += xs[i]
        if (i := i + 1) < len(xs):
            t += xs[i] * 10
    n = len(xs)
    j = 0
    while j < n:
        t += xs[j] if (n := n - 1) > j else 0
        j += 1
    if j < 3 and (j := 7) > 5:
        try:
            t += xs[j]
        except IndexError as e:
            print(e, j)
    return t


def held() -> None:
    a = Node(1)
    print(a.v + (a := Node(2)).v + a.v)
    nodes = [a, (a := Node(3, Node(4))), a]
    print([n.v for n in nodes], [n.next is None for n in nodes])
    xs = [Node(5)]
    ys = xs + (xs := [Node(6), Node(7)]) + xs
    print([n.v for n in ys])
    names = {"a": a}
    names[str(a.v)] = (a := Node(8))
    print([(k, n.v) for k, n in names.items()], a.v)


def main() -> None:
    held()
    print(use_global(3), use_global(0), count)
    s = cells(2)
    print(s(), s())
    print(list(chain(Node(1, Node(2, Node(100))))))
    print(deep(Node(1, Node(2, Node(3, Node(4))))))
    print(strings(["ab", "cd", "ef"]))
    print(big(50))
    print(bounds([1, 2, 3, 4]), bounds([5]))


if __name__ == "__main__":
    main()
