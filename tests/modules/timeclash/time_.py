"""A module of the program named time_: the standard module time is in the namespace
__snk_u_time, so the two never share a namespace."""

STEP = 3


def tick(n: int) -> int:
    return n + STEP
