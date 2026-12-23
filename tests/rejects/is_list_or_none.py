# error: 4:12: `is` is only supported as `is None` / `is not None`, and between
def f(xs: list[int] | None, ys: list[int]) -> bool:
    # (one that may be None is a union's value)
    return xs is ys
