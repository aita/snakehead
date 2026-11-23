"""A leaf module of functions only."""


class Negative(Exception):
    pass


def scale(n: int) -> int:
    return n * 2
