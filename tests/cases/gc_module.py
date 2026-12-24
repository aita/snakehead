# SPDX-License-Identifier: MIT
"""gc: a collection asked for, and the automatic ones held off."""
from __future__ import annotations

import gc
from gc import collect, isenabled

from snakehead import heap_info


class Node:
    def __init__(self, n: int) -> None:
        self.n = n
        self.me: Node | None = self  # (a cycle: CPython's collector's work too)


def churn(rounds: int) -> int:
    total = 0
    for i in range(rounds):
        node = Node(i)
        assert node.me is not None
        total += node.me.n
    return total


def held(rounds: int) -> int:
    """With the collections held off, put back whatever happens."""
    gc.disable()
    try:
        return churn(rounds)
    finally:
        gc.enable()


def figures() -> None:
    """Whether the collector ran, as its count of collections says."""
    gc.disable()
    before = heap_info().collections
    churn(100000)
    print("held:", heap_info().collections == before)
    gc.collect()
    asked = heap_info().collections
    print("asked for:", asked > before)
    gc.enable()
    for _ in range(100):
        churn(20000)
        if heap_info().collections > asked:
            break
    print("on again:", heap_info().collections > asked)


def main() -> None:
    print(gc.isenabled(), isenabled())
    keep = [Node(i) for i in range(100)]
    print(held(50000), gc.isenabled())
    gc.disable()
    gc.disable()
    print(isenabled())
    gc.collect()  # (one asked for is made all the same)
    collect(0)
    collect(generation=1)
    print(isenabled(), sum(node.n for node in keep))
    gc.enable()
    print(isenabled(), churn(50000))
    for generation in (-1, 3):
        try:
            gc.collect(generation)
        except ValueError as e:
            print("ValueError:", e)
    figures()


if __name__ == "__main__":
    main()
