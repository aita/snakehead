# Async functions' bodies, checked as generators' are: an await is an opaque part that gives the
# result or raises, and anything may happen meanwhile. Only a host runs a coroutine, so that
# this program only makes one (CPython warns that it was never awaited).


async def plus(x: int) -> int:
    return x + 1


async def last[T](xs: list[T]) -> T:
    return xs[-1]


async def text(x: int) -> str:
    y = await plus(x)
    if y > 2:
        raise ValueError
    try:
        return await last([str(y), "z"])
    finally:
        print("left")


def main() -> None:
    text(1)
    print("made")


main()
