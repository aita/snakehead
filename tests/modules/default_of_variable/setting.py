"""A variable that this module sets again."""
SIZE: int = 4


def grow(n: int) -> None:
    global SIZE
    SIZE = n


def here(n: int = SIZE) -> int:
    return n
