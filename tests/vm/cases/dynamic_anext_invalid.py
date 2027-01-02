# SPDX-License-Identifier: MIT
# snakehead: mode=python
# async for over an __anext__ that gives nothing to await
class F:
    def __init__(self, k): self.k = k
    def __aiter__(self): return self
    def __anext__(self):
        if self.k == 0: return self
        if self.k == 1: return 5
        if self.k == 2: raise ValueError("own")
        return self.co()
    async def co(self):
        self.k += 1
        if self.k > 6: raise StopAsyncIteration
        return self.k
    def __await__(self): 1 / 0
async def main(k):
    out = []
    async for x in F(k): out.append(x)
    return out, [y async for y in F(k)]
async def ag(n):
    for i in range(n): yield i
async def m2(): return [x async for x in ag(3)]
for k in range(4):
    try: main(k).send(None)
    except BaseException as e: print(type(e).__name__, e, repr(e.__cause__), repr(e.__context__))
try: m2().send(None)
except StopIteration as e: print(e.value)
