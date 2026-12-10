# error: 5:13: write Future[T], T the type of the job's result
from concurrent.futures import Future, InterpreterPoolExecutor


def wait(j: Future) -> None:
    j.result()
