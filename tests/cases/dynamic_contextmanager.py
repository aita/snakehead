# snakehead: mode=python
"""@contextmanager functions and methods without hints."""
import contextlib, time
@contextlib.contextmanager
def cd(x, log):
    log.append(x)
    try: yield x * 2
    finally: log.append("out")
l = []
with cd(3, l) as y: print(y)
with cd("a", l) as y: print(y)
try:
    with cd([1], l): raise KeyError("k")
except KeyError as e: print("caught", e)
print(l)
class R:
    def __init__(self): self.n = 0
    @contextlib.contextmanager
    def hold(self): self.n += 1; yield self; self.n -= 1
r = R()
with r.hold() as q: print(q.n, r is q)
print(r.n)
@contextlib.contextmanager
def sup():
    try: yield
    except ValueError: print("swallowed")
with sup(): raise ValueError
with contextlib.suppress(KeyError): {}["a"]
