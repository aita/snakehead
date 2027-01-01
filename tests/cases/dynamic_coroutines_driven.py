# snakehead: mode=python
"""Coroutines that the program drives itself with send(), throw() and close(), without an event loop."""


class Wait:
    """What a coroutine waits on: the driver sees `what`, and sends the answer."""

    def __init__(self, what):
        self.what = what

    def __await__(self):
        got = yield self.what
        return got


async def fibonacci(n: int) -> int:
    if n <= 1:
        return n
    return await fibonacci(n - 1) + await fibonacci(n - 2)


async def ask(name, *more, times=1, **kept):
    """The answers to a question."""
    out = []
    for i in range(times):
        out.append(await Wait(f"{name}{i}"))
    return out, more, kept


class Service:
    def __init__(self, base):
        self.base = base

    async def price(self, item):
        rate = await Wait("rate of " + item)
        return self.base * rate

    @staticmethod
    async def none():
        pass

    @classmethod
    async def named(cls):
        return cls.__name__, await Wait("cls")


class Dearer(Service):
    async def price(self, item):
        return 1 + await super().price(item)


def drive(coro, answers):
    asked = []
    value = None
    while True:
        try:
            asked.append(coro.send(value))
        except StopIteration as e:
            return e.value, asked
        value = answers.pop(0)


print(drive(fibonacci(12), []))
print(drive(ask("q", 1, 2, times=2, k=3), ["a", "b"]))
print(drive(Service(3).price("tea"), [5]), drive(Dearer(3).price("tea"), [5]))
print(drive(Service.none(), []), drive(Dearer.named(), [0]))


async def careful():
    try:
        await Wait("first")
    except ValueError as e:
        return "caught", str(e), await Wait("second")
    finally:
        print("left")


c = careful()
print(c.send(None), c.throw(ValueError("bad")))
try:
    c.send("last")
except StopIteration as e:
    print(e.value)
c = careful()
c.send(None)
c.close()
print(c.__name__, c.__qualname__, type(c).__name__)


async def twice():
    c = fibonacci(3)
    return await c, await c


async def no_awaitable():
    return await 5


for run in (
    lambda: fibonacci(1).send(1),
    lambda: twice().send(None),
    lambda: no_awaitable().send(None),
    lambda: c.send(None),
    lambda: iter(c),
    lambda: next(c),
):
    try:
        print(run())
    except (TypeError, RuntimeError) as e:
        print(type(e).__name__, e)


def outer(n):
    async def inner(k):
        return await Wait(k) + n

    return inner(n)


print(drive(outer(4), [6]))
