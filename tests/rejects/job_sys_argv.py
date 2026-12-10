# error: 10:5: grow, which runs as a job (submit() at line 15), reads sys.argv
import sys

from concurrent.futures import InterpreterPoolExecutor

pool = InterpreterPoolExecutor()


def grow(n: int) -> int:
    sys.argv.append(str(n))
    return n


def main() -> None:
    j = pool.submit(grow, 5)
    print(j.result())
