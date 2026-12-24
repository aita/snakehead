# error: 3:8: import of concurrent.interpreters: Snakehead does not support the module concurrent.interpreters (write `from concurrent.futures import InterpreterPoolExecutor, Future` (or ThreadPoolExecutor), or use async def and await of a host API's awaitables)
"""import concurrent.interpreters: only concurrent.futures's InterpreterPoolExecutor and Future."""
import concurrent.interpreters


def main() -> None:
    print(concurrent.interpreters.create)


if __name__ == "__main__":
    main()
