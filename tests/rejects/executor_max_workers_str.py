# error: 6:34: max_workers is an int or None here, not a str
from concurrent.futures import InterpreterPoolExecutor


def main() -> None:
    ex = InterpreterPoolExecutor("4")
    ex.shutdown()
