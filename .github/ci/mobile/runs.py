# SPDX-License-Identifier: MIT
"""An experiment (docs/design/mobile.md): large objects made, dropped and made again, more than the collector keeps
committed, so that their pages go back to the system and come again; what the program reads of them must be zero."""
import gc
import threading


class Node:
    def __init__(self, depth: int) -> None:
        self.kids = [Node(depth - 1), Node(depth - 1)] if depth > 0 else []


def fill(n: int) -> int:
    held = [bytearray(b"\xff") * n for _ in range(24)]
    return sum(b[n // 2] for b in held)


def zeroed(n: int) -> int:
    held = [bytearray(n) for _ in range(24)]
    return sum(1 for b in held for i in range(0, n, 4099) if b[i] == 0)


def tables(n: int) -> int:
    d = {i: str(i) for i in range(n)}
    return sum(len(v) for v in d.values())


def trees(out: list[int], at: int) -> None:
    for _ in range(4):
        out[at] += len(Node(11).kids)


for size in (4_000_000, 6_000_001, 5_000_000):
    print(fill(size))
    gc.collect()
    gc.collect()
    print(zeroed(size), tables(50_000))
counts = [0, 0, 0, 0]
workers = [threading.Thread(target=trees, args=(counts, i)) for i in range(4)]
for w in workers:
    w.start()
for w in workers:
    w.join()
print(counts)
