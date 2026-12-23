# error: 3:1: import of concurrent: Snakehead does not support the module concurrent (write `from concurrent.futures import InterpreterPoolExecutor, Future`
"""from concurrent import futures: the message names the spelling that works."""
from concurrent import futures


def main() -> None:
    print(futures.InterpreterPoolExecutor)


if __name__ == "__main__":
    main()
