"""A worker thread that a host leaves alone for a while: the collector's stops must not wait for the host, which is in no
script code and may not call again for long (waits_run.cpp; run.py under CPython)."""

import time
from threading import Thread


class Item:
    def __init__(self, n: int) -> None:
        self.n = n
        self.name = f"item {n}"


class World:
    def __init__(self) -> None:
        self.items = [Item(i) for i in range(1000)]
        self.rounds = 0
        self.longest = 0.0
        self.done = False


def work(w: World) -> None:
    last = time.perf_counter()
    while not w.done:
        for i in range(len(w.items)):
            w.items[i] = Item(w.items[i].n + 1)
        w.rounds += 1
        now = time.perf_counter()
        w.longest = max(w.longest, now - last)
        last = now


THREADS: list[Thread] = []


def setup() -> World:
    w = World()
    t = Thread(target=work, args=(w,))
    THREADS.append(t)
    t.start()
    return w


def frame(w: World, seconds: float) -> int:
    """A frame's work of the first thread's own."""
    until = time.perf_counter() + seconds
    n = 0
    while time.perf_counter() < until:
        n += len([i for i in range(100)])
    return n


def finish(w: World) -> str:
    w.done = True
    THREADS.pop().join()
    went_on = w.longest < 0.6 and w.rounds > 0
    return f"{len(w.items)} items, the worker {'went on' if went_on else 'was held'}, {w.items[7].n - w.rounds}"
