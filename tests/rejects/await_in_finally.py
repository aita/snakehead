# error: 12:13: yield from or await inside a try or a with in a finally clause is not supported yet
async def one() -> int:
    return 1


async def two() -> int:
    try:
        return 2
    finally:
        print("cleanup")
        try:
            await one()
        finally:
            print("inner")
