# error: 3:12: an empty list needs a type
def f(t: tuple[int, int]) -> int:
    a, b, *rest = t
    return a
