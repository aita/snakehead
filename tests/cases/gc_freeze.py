# SPDX-License-Identifier: MIT
"""gc.freeze(): what is alive stays, and what the program changes of it keeps what it refers to."""
from __future__ import annotations

import gc
from collections import deque
from typing import Callable, Iterator


class Node:
    def __init__(self, n: int, next: Node | None = None) -> None:
        self.n = n
        self.next = next
        self.name = f"node {n}"
        self.tags: list[str] = []
        self.size = 1


def names(node: Node | None) -> list[str]:
    out: list[str] = []
    while node is not None:
        out.append(node.name)
        node = node.next
    return out


def churn() -> int:
    """Garbage that takes the place of what was freed, and a collection."""
    gc.collect()
    junk = [Node(i, Node(-i)) for i in range(400)]
    texts = [f"junk {i} {i * i}" for i in range(400)]
    return len(junk) + len(texts)


def numbers() -> Iterator[Node]:
    last = Node(0)
    while True:
        last = Node(last.n + 1, last)
        yield last


def counter() -> Callable[[], Node]:
    held = Node(100)

    def step() -> Node:
        nonlocal held
        held = Node(held.n + 1)
        return held

    return step


def main() -> None:
    print(gc.get_freeze_count())
    nodes = [Node(i) for i in range(50)]
    ints = [1, 2, 3]
    big = [10**30]
    table = {i: Node(i) for i in range(10)}
    counts: dict[str, int] = {}
    seen = {f"k{i}" for i in range(4)}
    line: deque[Node] = deque([Node(7)])
    gen = numbers()
    step = counter()
    next(gen)
    gc.freeze()
    print(gc.get_freeze_count() > 0)
    churn()
    # a field, a list that grows and one whose elements change, numbers too
    nodes[3].next = Node(1003)
    nodes[4].name = "new " + str(nodes[4].n)
    nodes[5].tags.append("tag " + str(len(nodes)))
    nodes[6].size = 10**25
    nodes[7] = Node(1007)
    for i in range(300):
        nodes.append(Node(2000 + i))
        ints.append(i)
        big.append(10**20 + i)
        counts[f"key {i}"] = i
        seen.add(f"seen {i}")
        table[100 + i] = Node(i)
        line.append(Node(i))
    churn()
    nodes.sort(key=lambda k: -k.n)
    nodes.insert(1, Node(5))
    del nodes[2:20]
    line.popleft()
    a, b = next(gen), next(gen)
    c, d = step(), step()
    churn()
    print(sum(k.n for k in nodes), len(nodes), nodes[0].name, nodes[-1].name)
    print(nodes[-4].next is None, [names(k) for k in nodes if k.next is not None], [k.tags for k in nodes if k.tags], [k.size for k in nodes if k.size > 1])
    print(sum(ints), sum(big), len(counts), counts["key 299"], len(seen), "seen 77" in seen)
    print(sum(k.n for k in table.values()), sum(k.n for k in line), line[-1].name)
    print(a.name, b.name, b.next is a, c.name, d.name)
    # frozen again with what came since, and all given back
    gc.freeze()
    first = Node(1)
    nodes[0].next = first
    churn()
    first.next = Node(2)
    churn()
    print(names(nodes[0]))
    gc.unfreeze()
    print(gc.get_freeze_count())
    del nodes[5:]
    churn()
    print([k.name for k in nodes], names(nodes[0]), line[0].name)


main()
