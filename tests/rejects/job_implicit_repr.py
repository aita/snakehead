# error: 15:19: show, which runs as a job (submit() at line 27), reads the module variable prefix (through make, Item.__repr__ (implicitly))
from concurrent.futures import InterpreterPoolExecutor

pool = InterpreterPoolExecutor()

prefix = "item"
prefix = prefix + ":"


class Item:
    def __init__(self, n: int) -> None:
        self.n = n

    def __repr__(self) -> str:
        return f"{prefix}{self.n}"


def make(n: int) -> list[Item]:
    return [Item(i) for i in range(n)]


def show(n: int) -> str:
    return f"{make(n)}"


def main() -> None:
    j = pool.submit(show, 3)
    print(j.result())
