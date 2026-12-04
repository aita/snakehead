# error: 7:12: hits, which runs as a job (jobs.submit at line 11), reads the host value counter
from shapes import counter
from snakehead import jobs


def hits(n: int) -> int:
    return counter.n + n


def main() -> None:
    j = jobs.submit(hits, 2)
    print(j.result())
