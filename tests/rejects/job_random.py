# error: 10:12: roll, which runs as a job (submit() at line 14), uses the random module
import random

from concurrent.futures import InterpreterPoolExecutor

pool = InterpreterPoolExecutor()


def roll(n: float) -> float:
    return random.random() * n


def main() -> None:
    j = pool.submit(roll, 6.0)
    print(j.result())
