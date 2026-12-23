# error: 5:12: deriving from list[int] is not supported
"""Deriving from a built-in container is not supported."""


class Ints(list[int]):
    pass


print(len(Ints()))
