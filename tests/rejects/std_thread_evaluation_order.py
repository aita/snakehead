# error: 15:22: Thread's args= comes right after target= here, and name= after it (they are evaluated in that order)
"""What Thread's keywords evaluate runs in the order it is written: args= is evaluated with target=."""
from threading import Thread


def text(x: str) -> str:
    return x


def f(x: str) -> None:
    print(x)


a = Thread(target=f, name="constant", args=(text("a"),))
b = Thread(target=f, name=text("b"), args=(text("a"),))
