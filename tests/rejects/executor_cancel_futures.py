# error: 7:5: shutdown(cancel_futures=...) is not supported: a queued job always runs
from concurrent.futures import InterpreterPoolExecutor


def main() -> None:
    ex = InterpreterPoolExecutor()
    ex.shutdown(cancel_futures=True)
