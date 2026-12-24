# error: 10:5: quietly, which runs as a job (submit() at line 15), uses gc.collect, which a job cannot use yet (it uses the gc module): a job runs on another thread and reaches nothing of the caller's
import gc

from concurrent.futures import InterpreterPoolExecutor

pool = InterpreterPoolExecutor()


def quietly(n: int) -> int:
    gc.collect()
    return n


def main() -> None:
    j = pool.submit(quietly, 6)
    print(j.result())
