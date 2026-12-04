# error: 8:12: roll, which runs as a job (jobs.submit at line 12), uses the random module
import random

from snakehead import jobs


def roll(n: float) -> float:
    return random.random() * n


def main() -> None:
    j = jobs.submit(roll, 6.0)
    print(j.result())
