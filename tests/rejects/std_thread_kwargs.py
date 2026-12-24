# error: 10:22: Thread's kwargs= is not supported: pass the arguments by args=
"""Thread(kwargs=...)."""
from threading import Thread


def f(n: int) -> None:
    print(n)


t = Thread(target=f, kwargs={"n": 1})
