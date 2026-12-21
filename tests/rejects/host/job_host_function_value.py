# error: 9:9: count, which runs as a job (submit() at line 14), calls the host function total
from concurrent.futures import InterpreterPoolExecutor
from tables import total

pool = InterpreterPoolExecutor()


def count(key: str) -> int:
    f = total
    return f({key: 1})


def main() -> None:
    j = pool.submit(count, "a")
    print(j.result())
