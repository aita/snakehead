# SPDX-License-Identifier: MIT
"""How long one step of a thread's own collection takes: one thread, `live` objects of its own (lists of
nodes, and one list that holds them all), part of them replaced without end.

    python bench/threads/region.py LIVE ROUNDS
"""

import sys
from threading import get_ident


class Node:
    def __init__(self, key: int, left: "Node | None", right: "Node | None") -> None:
        self.key = key
        self.left = left
        self.right = right


def main() -> None:
    live = int(sys.argv[1]) if len(sys.argv) > 1 else 100000
    rounds = int(sys.argv[2]) if len(sys.argv) > 2 else 200000
    nodes: list[Node] = []
    for i in range(live):
        nodes.append(Node(i, nodes[i // 2] if i > 0 else None, None))
    seed = 1
    total = 0
    for i in range(rounds):
        seed = (seed * 1103515245 + 12345) % 2147483648
        at = seed % live
        old = nodes[at]
        nodes[at] = Node(old.key, old.left, Node(i, None, None))
        total += old.key % 7
    print(len(nodes), total % 2 < 2, get_ident() != 0)


if __name__ == "__main__":
    main()
