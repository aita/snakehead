# error: 11:16: show is claimed @realtime (line 9), but this calls label, which allocates a str (line 6)
from snakehead import realtime


def label(n: int) -> str:
    return f"n={n}"


@realtime
def show(n: int) -> int:
    return len(label(n))
