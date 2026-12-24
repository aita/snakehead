# error: 7:11: InterpreterPoolExecutor is imported by its name here, in a program without the other names of concurrent.futures: from concurrent.futures import InterpreterPoolExecutor, Future
"""from concurrent import futures: the message names the spelling that works."""
from concurrent import futures


def main() -> None:
    print(futures.InterpreterPoolExecutor)


if __name__ == "__main__":
    main()
