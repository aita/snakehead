# SPDX-License-Identifier: MIT
"""gc.disable() holds the collections of every thread off, gc.collect() makes one of what they share."""
from __future__ import annotations

import gc
import threading

from snakehead import heap_info


class Node:
    def __init__(self, n: int) -> None:
        self.n = n


shared: list[Node] = []
lock = threading.Lock()
seen: list[bool] = []


def work() -> None:
    before = heap_info().collections
    for i in range(30000):
        with lock:
            shared.append(Node(i))
            if len(shared) > 50:
                shared.clear()
    with lock:
        seen.append(gc.isenabled())
        seen.append(heap_info().collections == before)


def main() -> None:
    gc.disable()
    cycles = heap_info().shared_collections
    threads = [threading.Thread(target=work) for _ in range(3)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    print(seen, heap_info().shared_collections == cycles)
    before = heap_info().collections
    gc.collect()
    print(heap_info().collections > before, len(shared) <= 50, gc.isenabled())
    gc.enable()
    print(gc.isenabled())


if __name__ == "__main__":
    main()
