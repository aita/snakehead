# error: 12:7: comparing Callable[[], int] is not supported yet
from collections import deque
from typing import Callable


def one() -> int:
    return 1


fs: deque[Callable[[], int]] = deque([one])
print(len(fs), fs[0]())
print(fs.index(one))
