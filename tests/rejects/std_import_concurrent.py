# error: 3:8: import of concurrent.futures: Snakehead does not support the module concurrent (use snakehead.jobs, or async def and await of a host API's awaitables)
"""import concurrent.futures: no threads or processes."""
import concurrent.futures


def main() -> None:
    print(concurrent.futures.ThreadPoolExecutor)


if __name__ == "__main__":
    main()
