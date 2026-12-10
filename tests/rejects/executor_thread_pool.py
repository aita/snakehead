# error: 3:32: from concurrent.futures import ThreadPoolExecutor is not supported (only InterpreterPoolExecutor and Future: jobs on heaps of their own)
"""concurrent.futures's other executors are not supported: jobs run on heaps of their own."""
from concurrent.futures import ThreadPoolExecutor


def main() -> None:
    with ThreadPoolExecutor() as ex:
        print(ex)
