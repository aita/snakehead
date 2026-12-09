"""A module of the program named time_: the standard module time is in the namespace
snk::time and this one in snk::time_, so the two never share a namespace."""

STEP = 3


def tick(n: int) -> int:
    return n + STEP
