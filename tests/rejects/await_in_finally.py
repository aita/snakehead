# error: 10:9: yield from or await inside a finally clause is not supported yet
async def one() -> int:
    return 1


async def two() -> int:
    try:
        return 2
    finally:
        await one()
