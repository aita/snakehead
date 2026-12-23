# error: 10:33: Thread's daemon= is not supported yet: a program waits for its threads at its end
"""Thread(daemon=True): the program waits for its threads."""
from threading import Thread


def f(n: int) -> None:
    print(n)


t = Thread(target=f, args=(1,), daemon=True)
