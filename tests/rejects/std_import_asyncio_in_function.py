# error: 6:12: import of asyncio: Snakehead does not support the module asyncio (write `from concurrent.futures import InterpreterPoolExecutor, Future` (or ThreadPoolExecutor), or use async def and await of a host API's awaitables)
"""import asyncio inside a function: no asyncio."""


def main() -> None:
    import asyncio

    print(asyncio.run)


if __name__ == "__main__":
    main()
