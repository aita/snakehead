# error: 9:21: sizes, which runs as a job (submit() at line 13), calls the host function set_sum
from concurrent.futures import InterpreterPoolExecutor
from tables import set_sum

pool = InterpreterPoolExecutor()


def sizes(n: int) -> list[int]:
    return list(map(set_sum, [{n}, {n, n + 1}]))


def main() -> None:
    j = pool.submit(sizes, 2)
    print(j.result())
