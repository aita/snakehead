# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Coroutines that a program drives itself: await of objects with __await__, async with
class Aw:
    def __init__(self, v): self.v = v
    def __await__(self):
        x = yield self.v
        return (self.v, x)
async def f(a):
    r = await Aw(a)
    s = await g(r)
    return s
async def g(x):
    return [x, await Aw("in")]
c = f(1)
print(c.send(None), c.send("s1"))
try: c.send("s2")
except StopIteration as e: print(e.value)
c = f(2); c.send(None)
try: c.throw(ValueError("t"))
except ValueError as e: print("V", e)
c = f(3); c.close()
async def h():
    async with CM() as z: print("body", z)
    return 5
class CM:
    async def __aenter__(self): return "ent"
    async def __aexit__(self, *a): print("exit", a[0]); return True
try: h().send(None)
except StopIteration as e: print(e.value)
print(type(c).__name__)
def gen():
    r = yield from f(9).__await__()
    return r
G = gen(); print(next(G), G.send(1))
