# SPDX-License-Identifier: MIT
"""heap_info() and collect_for() in a program with threads: a long shared list changed while a cycle marks,
and a main thread that sleeps and joins while others allocate."""
from __future__ import annotations

import time
from threading import Thread

from snakehead.runtime import collect_for, heap_info


class Node:
    def __init__(self, n: int) -> None:
        self.xs = [n, n + 1]


LONG: list[int] = []
SHARED: list[Node] = []
OK: list[bool] = []


def work(n: int) -> None:
    mine = [Node(i) for i in range(100)]
    for f in range(8):
        for i in range(n):
            SHARED.append(Node(i))
        LONG[f] = f
        LONG.insert(0, f)
        LONG.pop(0)
        collect_for(100)
    h = heap_info()
    OK.append(all(m.xs[1] == m.xs[0] + 1 for m in mine) and 0.0 <= h.last_pause_us <= h.longest_pause_us)


def late(n: int) -> str:
    # an import in a function, which may wait for another thread's
    kept = Node(n)
    import bisect
    return f"{bisect.bisect_left([1, 2, 3], 2)} {kept.xs}"


def main() -> None:
    LONG.extend([i for i in range(20000)])
    texts: list[str] = []
    ts = [Thread(target=work, args=(40,)) for _ in range(3)] + [Thread(target=lambda: texts.append(late(4))) for _ in range(3)]
    for t in ts:
        t.start()
    time.sleep(0.02)
    for t in ts:
        t.join()
    h = heap_info()
    print(OK, len(SHARED), all(n.xs[1] == n.xs[0] + 1 for n in SHARED), len(LONG), sum(LONG[20:30]))
    print(texts, h.shared_collections >= 0, h.shared_bytes >= 0, h.longest_pause_us >= h.last_pause_us)


if __name__ == "__main__":
    main()
