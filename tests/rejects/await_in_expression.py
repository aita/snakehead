# error: 7:27: a yield or await in a branch of a conditional expression (evaluated only sometimes) is not supported: compute it into a variable first
async def one() -> int:
    return 1


async def two(fast: bool) -> int:
    return 2 if fast else await one()
