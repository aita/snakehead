# error: 9:16: total, which runs as a job (jobs.submit at line 17), reads the module variable scale (through grow)
from snakehead import jobs

scale = 3
scale = scale + 1


def grow(n: int) -> int:
    return n * scale


def total(n: int) -> int:
    return grow(n) + 1


def main() -> None:
    j = jobs.submit(total, 5)
    print(j.result())
