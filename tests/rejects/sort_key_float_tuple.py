# error: 3:27: a key of type tuple[float, int] is not supported yet
def f(xs: list[int]) -> list[int]:
    return sorted(xs, key=lambda x: (x / 2, x))
