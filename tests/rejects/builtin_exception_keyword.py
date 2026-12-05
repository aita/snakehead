# error: 3:11: ValueError() takes no keyword arguments (CPython raises TypeError)
def f(n: int) -> None:
    raise ValueError(message="bad")
