# error: 9:21: set_sum can only be called here
from concurrent.futures import InterpreterPoolExecutor
from tables import set_sum

pool = InterpreterPoolExecutor()


def sizes(n: int) -> list[int]:
    return list(map(set_sum, [{n}, {n, n + 1}]))


def main() -> None:
    j = pool.submit(sizes, 2)
    print(j.result())
