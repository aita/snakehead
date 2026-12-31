# SPDX-License-Identifier: MIT
"""What one operation on a shared container costs while a second thread is there (nanoseconds, the best of five runs), all by one thread:

    snakehead run bench/threads/operations.py --release
"""
import threading
import time
from collections.abc import Callable

N = 2000000


class Obj:
    def __init__(self, n: int) -> None:
        self.n = n


class World:
    def __init__(self) -> None:
        self.xs = [i for i in range(1000)]
        self.os = [Obj(i) for i in range(1000)]
        self.d = {i: i for i in range(1000)}
        self.ds = {str(i): i for i in range(1000)}
        self.s = {i for i in range(1000)}
        self.b = bytearray(1000)
        self.pairs = [(i, i) for i in range(1000)]
        self.lock = threading.Lock()
        self.n = 0


W = World()
LOOKED = threading.Event()
DONE = threading.Event()


def look() -> None:
    w = W
    w.n += len(w.xs) + len(w.os) + len(w.d) + len(w.ds) + len(w.s) + len(w.b) + len(w.pairs)
    LOOKED.set()
    DONE.wait()


def store(w: World) -> None:
    for i in range(N):
        w.xs[i % 1000] = i


def store_obj(w: World) -> None:
    o = w.os[0]
    for i in range(N):
        w.os[i % 1000] = o


def append_pop(w: World) -> None:
    for i in range(N // 2):
        w.xs.append(i)
        w.xs.pop()


def dict_store(w: World) -> None:
    for i in range(N):
        w.d[i % 1000] = i


def dict_str(w: World) -> None:
    ks = list(w.ds)
    for i in range(N):
        w.ds[ks[i % 1000]] = i


def dict_get(w: World) -> None:
    t = 0
    for i in range(N):
        t += w.d[i % 1000]
    w.n = t


def set_in(w: World) -> None:
    t = 0
    for i in range(N):
        if i % 2000 in w.s:
            t += 1
    w.n = t


def bytes_store(w: World) -> None:
    for i in range(N):
        w.b[i % 1000] = i % 256


def pair_read(w: World) -> None:
    t = 0
    for i in range(N):
        t += w.pairs[i % 1000][1]
    w.n = t


def read(w: World) -> None:
    t = 0
    for i in range(N):
        t += w.xs[i % 1000]
    w.n = t


def locked(w: World) -> None:
    for i in range(N):
        with w.lock:
            w.n += 1


def run(name: str, f: Callable[[World], None]) -> None:
    best = 1e9
    for _ in range(5):
        t = time.perf_counter()
        f(W)
        best = min(best, time.perf_counter() - t)
    print(f"{name:12} {best / N * 1e9:6.1f}")


t = threading.Thread(target=look)
t.start()
LOOKED.wait()
run("xs[i]=int", store)
run("xs[i]=obj", store_obj)
run("append/pop", append_pop)
run("d[int]=", dict_store)
run("d[str]=", dict_str)
run("d[int]", dict_get)
run("in set", set_in)
run("b[i]=", bytes_store)
run("pairs[i][1]", pair_read)
run("xs[i]", read)
run("with lock", locked)
DONE.set()
t.join()
