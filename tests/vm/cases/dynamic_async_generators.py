# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Async generators: asend(), athrow(), aclose(), what awaits in them; aiter() and anext()
class Aw:
    def __init__(self, v): self.v = v
    def __await__(self):
        x = yield self.v
        return x
async def ag(n):
    for i in range(n):
        x = await Aw(("wait", i))
        y = yield (i, x)
        print("sent", y)
async def use():
    out = []
    async for v in ag(3): out.append(v)
    out.append([v async for v in ag(2)])
    out.append({v[0]: v async for v in ag(3) if v[0] != 1})
    out.append([await Aw(k) for k in "ab"])
    g = (v async for v in ag(2))
    print(type(g).__name__)
    async for w in g: out.append(w)
    return out
def run(c, show=False):
    k = 0; r = None
    try:
        while True:
            y = c.send(r); k += 1; r = k
            if show: print("yielded", y)
    except StopIteration as e: return e.value
print(run(use(), True))
async def closes():
    try:
        try:
            yield 1
            yield 2
        finally:
            print("cleanup"); await Aw("c")
    except GeneratorExit: print("GE"); raise
async def m():
    g = closes()
    print(await g.__anext__()); await g.aclose(); await g.aclose()
    try: await g.__anext__()
    except StopAsyncIteration: print("SAI")
    g = closes(); print(await g.asend(None))
    try: await g.athrow(ValueError("t"))
    except ValueError as e: print("VE", e)
    print(await anext(ag(1)), await anext(ag(0), "dflt"))
    it = aiter(ag(1)); print(it is it.__aiter__())
    try:
        async for x in [1]: pass
    except TypeError as e: print(e)
    try:
        async with 5: pass
    except TypeError as e: print(e)
run(m())
class CM:
    def __init__(self, n, sup=False): self.n = n; self.sup = sup
    async def __aenter__(self): print("enter", self.n); await Aw(0); return self.n
    async def __aexit__(self, t, v, tb): print("exit", self.n, t, v); await Aw(0); return self.sup
async def w():
    async with CM(1) as a, CM(2) as b: print(a, b)
    async with (CM(3) as a, CM(4, True)):
        raise ValueError("x")
    for i in range(3):
        async with CM(i):
            if i == 0: continue
            if i == 1: break
    async with CM(9): return "ret"
print(run(w()))
async def f2():
    async for x in ag(3):
        if x[0] == 1: break
    else: print("no")
    async for x in ag(1): continue
    else: print("else")
run(f2())
