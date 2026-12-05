# error: 7:12: sum() of floats needs a float start: write sum(xs, 0.0) (of an empty list CPython gives back the int start, which a float cannot hold)
# SPEC.md 4.3 row 6 (b): sum() of floats with no float start. sum(xs, 0.0) is accepted;
# sum(xs) and sum(xs, 1) are rejected.


def total(xs: list[float]) -> float:
    return sum(xs)


print(total([]))
