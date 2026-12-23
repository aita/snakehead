# error: 3:5: not enough values to unpack (expected at least 3, got 2)
def f(t: tuple[int, int]) -> int:
    a, b, c, *rest = t
    return a
