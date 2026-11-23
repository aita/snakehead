# error: 3:15: await of the type int is not supported (only of a coroutine or a host awaitable)
async def two(x: int) -> int:
    y = await x
    return y
