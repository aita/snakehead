# error: 10:12: Thread's arguments are passed by keyword here: Thread(target=f, args=(...))
"""Thread's arguments are passed by keyword."""
from threading import Thread


def f(n: int) -> None:
    print(n)


t = Thread(None, f)
