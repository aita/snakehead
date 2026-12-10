# error: 3:8: import concurrent.futures: write `from concurrent.futures import InterpreterPoolExecutor, Future`
"""import concurrent.futures: its names are imported from it."""
import concurrent.futures


def main() -> None:
    print(concurrent.futures.InterpreterPoolExecutor)


if __name__ == "__main__":
    main()
