# SPDX-License-Identifier: MIT
# snakehead: mode=python
# async for over objects with __aiter__ and __anext__, in comprehensions too
class It:
    def __init__(self, n): self.n = n
    def __aiter__(self): return self
    async def __anext__(self):
        if self.n == 0: raise StopAsyncIteration
        self.n -= 1
        return self.n
async def f():
    out = []
    async for x in It(3): out.append(x)
    else: out.append("end")
    async for x in It(3):
        if x == 1: break
    return out
def run(c):
    try:
        while True: c.send(None)
    except StopIteration as e: return e.value
print(run(f()))
async def cc(): return [x async for x in It(3) if x], {x: x async for x in It(2)}
print(run(cc()))
