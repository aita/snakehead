from __future__ import annotations
import time
class Rec:
    pass
class W(Rec):
    def __init__(self) -> None:
        self.count: int = 0
        self.dest: int = 1
class H(Rec):
    def __init__(self) -> None:
        self.work: int = 5
        self.count: int = 0
def wf(x: int, d: W) -> int:
    d.count = d.count + 1
    if d.count > 1000:
        d.count = 0
    return d.count + x
def hf(x: int, d: H) -> int:
    d.work = (d.work + 2) & 1023
    d.count = d.count + 1
    return d.work
class Task:
    def __init__(self, link: Task | None, handle: Rec, fn: int) -> None:
        self.link: Task | None = link
        self.handle: Rec = handle
        self.fn: int = fn
    def run(self, x: int) -> int:
        h = self.handle
        if self.fn == 0:
            if isinstance(h, W):
                return wf(x, h)
        else:
            if isinstance(h, H):
                return hf(x, h)
        raise TypeError("general path")
def go(n: int) -> int:
    t: Task | None = None
    for i in range(50):
        t = Task(t, W(), 0)
        t = Task(t, H(), 1)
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
