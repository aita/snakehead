# error: 8:21: submit() takes a module-level function by its name: a job reaches nothing of its caller's, so not a lambda
from concurrent.futures import InterpreterPoolExecutor

pool = InterpreterPoolExecutor()


def main() -> None:
    j = pool.submit(lambda: 1)
    print(j.result())
