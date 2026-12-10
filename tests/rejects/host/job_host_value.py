# error: 9:12: hits, which runs as a job (submit() at line 13), reads the host value counter
from shapes import counter
from concurrent.futures import InterpreterPoolExecutor

pool = InterpreterPoolExecutor()


def hits(n: int) -> int:
    return counter.n + n


def main() -> None:
    j = pool.submit(hits, 2)
    print(j.result())
