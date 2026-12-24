"""A list comprehension at the line and column of another module's generator expression."""

import other
from other import stop


# (the same place as in other.py)
def f(xs: list[int]) -> int:
    return max(xs + [stop(x) for x in xs])


for g in [f, other.f]:
    try:
        print(g([1]))
    except (StopIteration, RuntimeError) as e:
        print(type(e).__name__)
