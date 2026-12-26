# snakehead: dynamic
class Rec: pass
class W(Rec):
    def __init__(self):
        self.count = 0
        self.dest = 1
class H(Rec):
    def __init__(self):
        self.work = 5
        self.count = 0
class Task:
    def __init__(self, link, handle, fn):
        self.link = link
        self.handle = handle
        self.fn = fn
    def run(self, x):
        f = self.fn
        return f(x, self.handle)
def go(n):
    def wf(x, d):
        d.count = d.count + 1
        if d.count > 1000:
            d.count = 0
        return d.count + x
    def hf(x, d):
        d.work = (d.work + 2) & 1023
        d.count = d.count + 1
        return d.work
    t = None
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
import time
for r in range(5):
    t0 = time.perf_counter_ns()
    v = go(100000)
    print(v, (time.perf_counter_ns() - t0) // 1000000, "ms")
