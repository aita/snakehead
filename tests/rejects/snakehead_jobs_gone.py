# error: 2:23: from snakehead import jobs: snakehead.jobs is gone; write `from concurrent.futures import InterpreterPoolExecutor` and submit to an executor
from snakehead import jobs


def main() -> None:
    print(jobs)
