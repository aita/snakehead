# error: 6:12: import of asyncio: Snakehead does not support the module asyncio (use the engine's coroutine and job APIs)
"""import asyncio inside a function: no asyncio or threading."""


def main() -> None:
    import asyncio

    print(asyncio.run)


if __name__ == "__main__":
    main()
