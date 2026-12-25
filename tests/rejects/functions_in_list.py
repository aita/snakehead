# error: 11:7: comparing Callable[[], int] is not supported yet
from typing import Callable


def one() -> int:
    return 1


fs: list[Callable[[], int]] = [one]
print(len(fs), fs[0]())
print(one in fs)
