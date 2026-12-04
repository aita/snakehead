# error: 7:21: set_sum can only be called here
from snakehead import jobs
from tables import set_sum


def sizes(n: int) -> list[int]:
    return list(map(set_sum, [{n}, {n, n + 1}]))


def main() -> None:
    j = jobs.submit(sizes, 2)
    print(j.result())
