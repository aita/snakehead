# error: 6:12: sum() of floats needs a float start: write sum(xs, 0.0) (of an empty list CPython gives back the int start, which a float cannot hold)
# SPEC.md 4.3 row 6 (b): an int start is not a float start.


def total(xs: list[float]) -> float:
    return sum(xs, 1)


print(total([0.5]))
