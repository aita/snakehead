# error: 10:19: expected Callable[[A], None], got Callable[[int, int], None] (the arguments in args= are those of target=, each with its type; for one that is left to its default, target=lambda: f(...))
"""A target with a parameter left to its default."""
from threading import Thread


def f(a: int, b: int = 3) -> None:
    print(a, b)


t = Thread(target=f, args=(1,))
