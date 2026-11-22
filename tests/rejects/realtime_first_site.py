# error: 7:5: step is claimed @realtime (line 5), but this calls grow, which appends to a list, which can allocate (line 12)
from snakehead import realtime


@realtime
def step(xs: list[int]) -> None:
    grow(xs)   # the first site, though grow is found unsafe only after the line below
    xs.append(1)


def grow(xs: list[int]) -> None:
    xs.append(2)
