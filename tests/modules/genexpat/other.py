"""The generator expression."""


def stop(x: int) -> int:
    raise StopIteration


def f(xs: list[int]) -> int:
    return max(list(stop(-x) for x in xs))
