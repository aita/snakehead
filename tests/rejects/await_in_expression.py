# error: 7:12: await is supported only as a statement, or as the whole value of an assignment to a name or of a return
async def one() -> int:
    return 1


async def two() -> int:
    return await one() + 1
