# error: 10:28: parameter xs of total is a list[int], which is not sendable
from snakehead import jobs


def total(xs: list[int]) -> int:
    return sum(xs)


def main() -> None:
    j = jobs.submit(total, [1, 2, 3])
    print(j.result())
