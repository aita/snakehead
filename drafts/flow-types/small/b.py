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
class TaskBase:
    def __init__(self, link: TaskBase | None) -> None:
        self.link: TaskBase | None = link
    def run(self, x: int) -> int:
        raise NotImplementedError
class Task[D](TaskBase):
    def __init__(self, link: TaskBase | None, handle: D, fn: Callable[[int, D], int]) -> None:
        super().__init__(link)
        self.handle: D = handle
        self.fn: Callable[[int, D], int] = fn
    def run(self, x: int) -> int:
        f = self.fn
        return f(x, self.handle)
def wf(x: int, d: W) -> int:
    d.count = d.count + 1
    if d.count > 1000:
        d.count = 0
    return d.count + x
def hf(x: int, d: H) -> int:
    d.work = (d.work + 2) & 1023
    d.count = d.count + 1
    return d.work
def go(n: int) -> int:
    t: TaskBase | None = None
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
