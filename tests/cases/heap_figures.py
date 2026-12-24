# SPDX-License-Identifier: MIT
"""The heap's figures and the collector's work for what is left of a frame (snakehead.heap_info, collect_for)."""
from __future__ import annotations

from snakehead import HeapInfo, collect_for, heap_info, noalloc


class Node:
    def __init__(self, n: int) -> None:
        self.n = n
        self.next: Node | None = None


def build(n: int) -> Node:
    first = Node(0)
    for i in range(1, n):
        node = Node(i)
        node.next = first
        first = node
    return first


def total(node: Node | None) -> int:
    t = 0
    while node is not None:
        t += node.n
        node = node.next
    return t


@noalloc
def sound(h: HeapInfo) -> bool:
    return 0 <= h.live_bytes <= h.used_bytes and 0.0 <= h.last_pause_us <= h.longest_pause_us


def kept_over(us: int) -> int:
    """What a frame holds stays, in a statement with others too."""
    kept = build(300)
    seen = [total(build(20)), int(collect_for(us)) * 0, total(kept)]
    return sum(seen)


def main() -> None:
    before = heap_info()
    print(sound(before), before.collections >= 0)
    keep = build(20000)
    # (when a collection is due is the build's own choice: on the register VM it comes later)
    for frame in range(20000):
        build(500)
        collect_for(200)
        if frame >= 200 and heap_info().collections > before.collections:
            break
    # (with every program's objects shared and a collection at each safe point there is always one under way)
    for _ in range(1000):
        if collect_for(1000):
            break
    after = heap_info()
    print(sound(after), after.collections > before.collections, total(keep))
    print(kept_over(0), kept_over(-5), kept_over(100), kept_over(10**30))
    # whether a collection is under way now, after what the lines above allocated, no build promises
    ended = collect_for(0)
    print(type(ended).__name__, type(after).__name__, after.collections == after.collections)


if __name__ == "__main__":
    main()
