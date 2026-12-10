# error: 11:16: total, which runs as a job (submit() at line 19), reads the module variable scale (through grow)
from concurrent.futures import InterpreterPoolExecutor

pool = InterpreterPoolExecutor()

scale = 3
scale = scale + 1


def grow(n: int) -> int:
    return n * scale


def total(n: int) -> int:
    return grow(n) + 1


def main() -> None:
    j = pool.submit(total, 5)
    print(j.result())
