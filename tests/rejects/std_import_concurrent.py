# error: 3:8: import of concurrent.futures: snakehead does not support the module concurrent (use the engine's coroutine and job APIs)
"""import concurrent.futures: no threads or processes."""
import concurrent.futures


def main() -> None:
    print(concurrent.futures.ThreadPoolExecutor)


if __name__ == "__main__":
    main()
