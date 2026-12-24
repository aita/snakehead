# error: 11:27: Thread's args= is a tuple written at the call: args=(a, b)
"""Thread's args= is written at the call, so that its types are checked."""
from threading import Thread


def f(n: int) -> None:
    print(n)


a = (1,)
t = Thread(target=f, args=a)
