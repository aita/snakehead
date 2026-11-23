# error: 2:15: dict keys must be int, float, str, bool, an Enum or a tuple of them yet
def f(d: dict[tuple[int, tuple[int, int]], int]) -> None:
    pass
