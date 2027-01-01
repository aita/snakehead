# SPDX-License-Identifier: MIT
"""A program under a C++ host that drives it frame by frame (frames_run.cpp), with worker threads that change a
table all the while: how long a frame, and the collector between two, are held up by the stops.

    snakehead build bench/threads/frames.py --manifest-path bench/threads/frames.toml --config build.cxx-modules=true --release
    frames.exe THREADS LIVE FRAMES
"""

from threading import Lock, Thread


class Node:
    def __init__(self, key: int, left: "Node | None") -> None:
        self.key = key
        self.left = left


class Shard:
    """One of the table's parts, changed under its own lock: no two threads race."""

    def __init__(self, size: int) -> None:
        self.nodes: list[Node] = []
        self.by_key: dict[int, Node] = {}
        self.lock = Lock()
        for i in range(size):
            self.nodes.append(Node(i, self.nodes[i // 2] if i > 0 else None))


class World:
    def __init__(self, live: int) -> None:
        self.shards = [Shard(live // 64) for _ in range(64)]
        self.stop = False
        self.seed = 1
        self.sum = 0
        self.workers: list[Thread] = []


def change(w: World, seed: int, n: int) -> int:
    for i in range(n):
        seed = (seed * 1103515245 + 12345) % 2147483648
        s = w.shards[seed % 64]
        with s.lock:
            at = (seed // 64) % len(s.nodes)
            old = s.nodes[at]
            s.nodes[at] = Node(old.key, old.left)
            s.by_key[at % 1000] = old
    return seed


def work(w: World, who: int) -> None:
    seed = who * 7919 + 2
    while not w.stop:
        seed = change(w, seed, 1000)


def setup(threads: int, live: int) -> World:
    w = World(live)
    for k in range(threads):
        t = Thread(target=work, args=(w, k))
        w.workers.append(t)
        t.start()
    return w


def frame(w: World) -> None:
    w.seed = change(w, w.seed, 2000)
    w.sum += w.seed % 7


def finish(w: World) -> int:
    w.stop = True
    for t in w.workers:
        t.join()
    return sum(len(s.nodes) for s in w.shards)
