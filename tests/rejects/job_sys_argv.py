# error: 8:5: grow, which runs as a job (jobs.submit at line 13), reads sys.argv
import sys

from snakehead import jobs


def grow(n: int) -> int:
    sys.argv.append(str(n))
    return n


def main() -> None:
    j = jobs.submit(grow, 5)
    print(j.result())
