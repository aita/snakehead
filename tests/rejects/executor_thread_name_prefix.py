# error: 6:10: InterpreterPoolExecutor(thread_name_prefix=...) is not supported (only max_workers)
from concurrent.futures import InterpreterPoolExecutor


def main() -> None:
    ex = InterpreterPoolExecutor(2, thread_name_prefix="worker")
    ex.shutdown()
