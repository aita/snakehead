# SPDX-License-Identifier: MIT
"""How long the collector stops a program's threads (SPEC.md 5.3 T5): `threads` threads share a
table of `live` objects, replace parts of it without end, and keep a part to themselves.

    python bench/threads/pauses.py THREADS LIVE ROUNDS [locked]

locked: each part of the table is changed under a lock of its own, so that no two threads race and the
program is right under --threads=racy too.
"""

import sys
from threading import Lock, Thread


class Node:
    def __init__(self, key: int, left: "Node | None", right: "Node | None") -> None:
        self.key = key
        self.left = left
        self.right = right


class Shard:
    """One of the table's parts: chains of nodes in a list, changed under no lock of the program."""

    def __init__(self, size: int) -> None:
        self.nodes: list[Node] = []
        self.by_key: dict[int, Node] = {}
        self.size = size
        self.lock = Lock()


def fill(s: Shard, n: int) -> None:
    for i in range(n):
        s.nodes.append(Node(i, s.nodes[i // 2] if i > 0 else None, None))


def replace(s: Shard, at: int, i: int) -> Node:
    old = s.nodes[at]
    s.nodes[at] = Node(old.key, old.left, Node(i, None, None))
    s.by_key[at % 1000] = old
    return old


def work(
    shards: list[Shard],
    who: int,
    rounds: int,
    out: list[int],
    lock: Lock,
    locked: bool,
) -> None:
    mine: list[Node] = []
    for i in range(2000):
        mine.append(Node(i, mine[i // 2] if i > 0 else None, None))
    total = 0
    seed = who * 7919 + 1
    for i in range(rounds):
        seed = (seed * 1103515245 + 12345) % 2147483648
        s = shards[seed % len(shards)]
        at = (seed // 64) % s.size
        if locked:
            with s.lock:
                old = replace(s, at, i)
        else:
            old = replace(s, at, i)
        mine[i % 2000] = Node(i, mine[(i * 7) % 2000], None)
        if i % 2000 == 0:
            mine[1].left = None
            total += old.key % 7
        mine[(i * 13) % 2000].left = None
    with lock:
        out.append(total % 2)


def main() -> None:
    threads = int(sys.argv[1]) if len(sys.argv) > 1 else 4
    live = int(sys.argv[2]) if len(sys.argv) > 2 else 20000
    rounds = int(sys.argv[3]) if len(sys.argv) > 3 else 20000
    count = 64
    shards = [Shard(live // count) for _ in range(count)]
    for s in shards:
        fill(s, s.size)
    out: list[int] = []
    lock = Lock()
    locked = len(sys.argv) > 4 and sys.argv[4] == "locked"
    ts = [
        Thread(target=work, args=(shards, i, rounds, out, lock, locked))
        for i in range(threads)
    ]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(len(out), sum(len(s.nodes) for s in shards))


if __name__ == "__main__":
    main()
