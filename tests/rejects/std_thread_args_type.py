# error: 10:28: expected int, got str
"""Thread's arguments are checked against its target's parameters."""
from threading import Thread


def f(n: int) -> None:
    print(n)


t = Thread(target=f, args=("x",))
