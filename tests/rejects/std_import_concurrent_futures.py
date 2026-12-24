# error: 7:11: InterpreterPoolExecutor is imported by its name here, in a program without the other names of concurrent.futures: from concurrent.futures import InterpreterPoolExecutor, Future
"""import concurrent.futures: its names are imported from it."""
import concurrent.futures


def main() -> None:
    print(concurrent.futures.InterpreterPoolExecutor)


if __name__ == "__main__":
    main()
