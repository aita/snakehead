# error: 10:5: expected int, got str
"""A class attribute keeps its type."""


class Counter:
    made = 0


def start() -> None:
    Counter.made = "a"


start()
