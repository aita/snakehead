# error: 15:16: find, which runs as a job (submit() at line 23), reads the module variable calls (through Key.__eq__ (implicitly))
from concurrent.futures import InterpreterPoolExecutor

pool = InterpreterPoolExecutor()

calls = 0
calls = calls + 1


class Key:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        return calls > 0 and isinstance(other, Key) and other.n == self.n


def find(n: int) -> bool:
    return Key(n) in [Key(1), Key(2)]


def main() -> None:
    j = pool.submit(find, 2)
    print(j.result())
