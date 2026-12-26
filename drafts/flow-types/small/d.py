from __future__ import annotations
from collections.abc import Callable
import time
class W:
    def __init__(self) -> None:
        self.count: int = 0
        self.dest: int = 1
class H:
    def __init__(self) -> None:
        self.work: int = 5
        self.count: int = 0
def wf(x: int, d: W | H) -> int:
    if isinstance(d, W):
        d.count = d.count + 1
        if d.count > 1000:
            d.count = 0
        return d.count + x
    raise TypeError("general path")
def hf(x: int, d: W | H) -> int:
    if isinstance(d, H):
        d.work = (d.work + 2) & 1023
        d.count = d.count + 1
        return d.work
    raise TypeError("general path")
class Task:
    def __init__(self, link: Task | None, handle: W | H, fn: Callable[[int, W | H], int]) -> None:
        self.link: Task | None = link
        self.handle: W | H = handle
        self.fn: Callable[[int, W | H], int] = fn
    def run(self, x: int) -> int:
        f = self.fn
        return f(x, self.handle)
def go(n: int) -> int:
    t: Task | None = None
    for i in range(50):
        t = Task(t, W(), wf)
        t = Task(t, H(), hf)
    s = 0
    for k in range(n):
        p = t
        while p is not None:
            s += p.run(k & 7)
            p = p.link
    return s
for r in range(5):
    t0 = time.perf_counter_ns()
    v = go(100000)
    print(v, (time.perf_counter_ns() - t0) // 1000000, "ms")
