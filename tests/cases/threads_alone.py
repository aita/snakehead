# SPDX-License-Identifier: MIT
"""A program that imports threading for its locks alone and never makes a second one: built without what more than one would need."""

import queue
import threading
from threading import Condition, Event, RLock

LOCK = threading.Lock()
TABLE: dict[int, list[int]] = {}
LAST: list[int] | None = None


class Item:
    def __init__(self, n: int) -> None:
        self.n = n
        self.next: Item | None = None


def fill(n: int) -> int:
    global LAST
    kept: Item | None = None
    for i in range(n):
        with LOCK:
            row = TABLE.setdefault(i % 10, [])
            row.append(i)
            LAST = row
        item = Item(i)
        item.next = kept if i % 50 else None
        kept = item
    total = 0
    while kept is not None:
        total += kept.n
        kept = kept.next
    if LAST is not None:
        total += len(LAST)
    return total


def waits() -> list[bool]:
    done = Event()
    out = [done.wait(0.001)]
    done.set()
    out.append(done.wait())
    changed = Condition()
    with changed:
        out.append(changed.wait(0.001))
        changed.notify_all()
    again = RLock()
    with again, again:
        out.append(again.acquire(blocking=False))
        again.release()
    out.append(LOCK.acquire(timeout=0.01))
    out.append(LOCK.acquire(timeout=0.01))
    LOCK.release()
    try:
        LOCK.release()
    except RuntimeError as e:
        print(e)
    return out


def queued() -> int:
    q: queue.Queue[int] = queue.Queue(maxsize=3)
    for i in range(3):
        q.put(i)
    try:
        q.put(3, block=False)
    except queue.Full:
        print("full")
    return q.get() + q.get() + q.get()


print(fill(5000), sum(len(row) for row in TABLE.values()))
print(waits(), queued(), threading.get_ident() == threading.get_ident())
