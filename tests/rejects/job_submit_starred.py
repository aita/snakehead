# error: 13:30: submit(add, *args): unpacking arguments at a submit is not supported yet; pass each argument
"""A starred argument at a submit is not counted as one argument."""
from concurrent.futures import InterpreterPoolExecutor


def add(a: int, b: int) -> int:
    return a + b


def main() -> None:
    xs = (1, 2)
    with InterpreterPoolExecutor(2) as ex:
        print(ex.submit(add, *xs).result())


if __name__ == "__main__":
    main()
