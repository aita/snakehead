# error: 10:9: await outside an async def
from collections.abc import Coroutine


async def one() -> int:
    return 1


def main() -> None:
    x = await one()
