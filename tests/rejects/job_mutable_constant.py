# error: 10:12: total, which runs as a job (jobs.submit at line 14), reads the module variable SIZES
from typing import Final

from snakehead import jobs

SIZES: Final = [1, 2, 3]


def total(n: int) -> int:
    return SIZES[0] + n


def main() -> None:
    j = jobs.submit(total, 5)
    print(j.result())
