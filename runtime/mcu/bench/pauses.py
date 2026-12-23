# SPDX-License-Identifier: MIT
"""Collection pauses against the live heap (docs/design/consoles.md): for each number of live
objects, how long a whole collection takes with them kept, and what is live then."""
from console import collect, live_bytes


class Node:
    def __init__(self, value: int, next: "Node | None") -> None:
        self.value = value
        self.next = next


def chain(n: int) -> Node | None:
    head: Node | None = None
    for i in range(n):
        head = Node(i, head)
    return head


def main() -> None:
    for n in (0, 100, 500, 1000, 2000, 4000):
        kept = chain(n)
        collect()
        us = collect()
        count = 0
        node = kept
        while node is not None:
            count += 1
            node = node.next
        print(f"{count} objects, {live_bytes()} bytes live: {us} us")


if __name__ == "__main__":
    main()
