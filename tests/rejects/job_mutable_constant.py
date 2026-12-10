# error: 12:12: total, which runs as a job (submit() at line 16), reads the module variable SIZES
from typing import Final

from concurrent.futures import InterpreterPoolExecutor

pool = InterpreterPoolExecutor()

SIZES: Final = [1, 2, 3]


def total(n: int) -> int:
    return SIZES[0] + n


def main() -> None:
    j = pool.submit(total, 5)
    print(j.result())
