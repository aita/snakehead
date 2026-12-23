# SPDX-License-Identifier: MIT
"""The collector's pauses with one large list and one large dict that every thread changes.

python bench/threads/large.py THREADS LIVE ROUNDS
"""

import sys
from threading import Thread


class Node:
    def __init__(self, key: int, next: "Node | None") -> None:
        self.key = key
        self.next = next


class Table:
    def __init__(self) -> None:
        self.big: list[Node] = []
        self.d: dict[int, Node] = {}


def work(t: Table, who: int, rounds: int) -> None:
    seed = who + 1
    n = len(t.big)
    for i in range(rounds):
        seed = (seed * 1103515245 + 12345) % 2147483648
        at = seed % n
        t.big[at] = Node(at, None)
        t.d[at] = t.big[(at * 7) % n]


def main() -> None:
    n = int(sys.argv[2])
    t = Table()
    for i in range(n):
        t.big.append(Node(i, None))
        t.d[i] = t.big[i]
    ts = [
        Thread(target=work, args=(t, k, int(sys.argv[3])))
        for k in range(int(sys.argv[1]))
    ]
    for x in ts:
        x.start()
    for x in ts:
        x.join()
    print(len(t.big), len(t.d))


if __name__ == "__main__":
    main()
