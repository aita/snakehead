# error: 12:9: Future.cancel() is not supported by Snakehead yet (a Future has result() and done())
from concurrent.futures import InterpreterPoolExecutor


def one() -> int:
    return 1


def main() -> None:
    with InterpreterPoolExecutor() as ex:
        f = ex.submit(one)
        f.cancel()
