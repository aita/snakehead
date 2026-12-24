# error: 10:19: expected Callable[[A, B], None], got Callable[[int], None]
"""More arguments than the target takes."""
from threading import Thread


def f(n: int) -> None:
    print(n)


t = Thread(target=f, args=(1, 2))
