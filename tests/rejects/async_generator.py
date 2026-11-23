# error: 2:1: async generators (yield in an async def) are not supported
async def ticks() -> None:
    yield
