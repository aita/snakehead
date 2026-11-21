# error: 7:12: step is claimed @realtime (line 5), but this allocates a list
from snakehead import realtime


@realtime
def step(x: int) -> list[int]:
    return [x, x + 1]
