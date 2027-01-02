# SPDX-License-Identifier: MIT
# snakehead: mode=python
# __getattribute__, with a __getattr__ and without
class G:
    count = 0
    def __init__(self): self.v = 1; self.calls = []
    def __getattribute__(self, n):
        if n == "hidden": raise AttributeError("hidden!")
        r = object.__getattribute__(self, n)
        if n not in ("calls",) and not n.startswith("__"): object.__getattribute__(self, "calls").append(n)
        return r
    def __getattr__(self, n): return "late " + n
    def m(self, a, b=2): return self.v + a + b
g = G(); print(g.v, g.m(1), g.m(1, b=5), g.hidden, g.other, g.calls)
print(getattr(g, "v"), getattr(g, "zz", 3), hasattr(g, "hidden"), g.count, G.count)
g.v += 4; print(g.v)
class H(G):
    def go(self): return self.m(10)
print(H().go(), H().hidden)
def use(o): return o.v
class Plain: v = "plain"
print(use(g), use(Plain()), use(Plain))
class Proxy:
    def __init__(self, target): object.__setattr__(self, "_t", target)
    def __getattribute__(self, n):
        return getattr(object.__getattribute__(self, "_t"), n)
    def __setattr__(self, n, v): setattr(object.__getattribute__(self, "_t"), n, v)
    def __delattr__(self, n): delattr(object.__getattribute__(self, "_t"), n)
t = Plain(); p = Proxy(t); p.x = 1; print(t.x, p.x, p.v); del p.x; print(hasattr(t, "x"))
import os
print(os.path.join("a", "b"), "x".upper(), [1].count(1))
class NoGet:
    def __getattribute__(self, n): raise AttributeError(n)
try: NoGet().x
except AttributeError as e: print("AE", e)
print(hasattr(NoGet(), "y"), getattr(NoGet(), "y", None))
