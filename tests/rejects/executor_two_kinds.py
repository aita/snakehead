# error: 3:32: a program that uses ThreadPoolExecutor cannot use InterpreterPoolExecutor too yet: their Futures are of two kinds here (a job's result comes from a heap of its own)
"""The two executors' Futures are of two kinds here: a program has one of them."""
from concurrent.futures import InterpreterPoolExecutor, ThreadPoolExecutor


def main() -> None:
    with ThreadPoolExecutor() as a, InterpreterPoolExecutor() as b:
        print(a.submit(len, "x").result(), b)
