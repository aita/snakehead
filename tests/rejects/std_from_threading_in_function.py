# error: 6:5: import of threading: Snakehead does not support the module threading (write `from concurrent.futures import InterpreterPoolExecutor, Future`, or use async def and await of a host API's awaitables)
"""from threading import Thread inside a function."""


def main() -> None:
    from threading import Thread

    print(Thread)


if __name__ == "__main__":
    main()
