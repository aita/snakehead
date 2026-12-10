# error: 11:10: outer, which runs as a job (submit() at line 18), uses an InterpreterPoolExecutor (a job inside a job is not supported yet)
"""A job may not make an executor of its own (a job inside a job)."""
from concurrent.futures import InterpreterPoolExecutor


def inner(n: int) -> int:
    return n + 1


def outer(n: int) -> int:
    ex = InterpreterPoolExecutor(1)
    ex.shutdown()
    return n


def main() -> None:
    with InterpreterPoolExecutor() as ex:
        print(ex.submit(outer, 1).result())
