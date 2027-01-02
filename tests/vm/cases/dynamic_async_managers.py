# SPDX-License-Identifier: MIT
# snakehead: mode=python
# asynccontextmanager, async comprehensions in expressions, async generators as methods
import types
from contextlib import asynccontextmanager
@asynccontextmanager
async def res(x):
    print("open", x)
    try: yield x
    finally: print("close", x)
async def m():
    async with res(1) as r: print(r)
    try:
        async with res(2): raise ValueError("b")
    except ValueError as e: print("caught", e)
    print([[y async for y in ag(x)] for x in range(3)])
    print([x + y async for x in ag(2) async for y in ag(2)], [x for x in [1, 2] if await co(x)])
    print(sum([x async for x in ag(4)]), {x async for x in ag(2)}, "%s" % [x async for x in ag(1)])
    while [x async for x in ag(1)] and True: break
    return [x async for x in ag(2)]
async def ag(n):
    for i in range(n): yield i
async def co(x): return x > 1
def run(c):
    try: c.send(None)
    except StopIteration as e: return e.value
print(run(m()))
g = ag(1); print(type(g).__name__, isinstance(g, types.AsyncGeneratorType), hasattr(g, "asend"), g.__name__)
class K:
    async def gen(self, n):
        yield self
        yield n
    @classmethod
    async def c(cls): yield cls.__name__
    async def __aiter__(self):
        for i in range(2): yield i
async def k():
    async for x in K(): print(x)
    async for x in K.c(): print(x)
    return [type(x).__name__ async for x in K().gen(3)]
print(run(k()))
def sync():
    async def inner():
        yield 1
        return
    return run(first(inner()))
async def first(g):
    async for x in g: return x
print(sync())
