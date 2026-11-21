# error: 12:9: check is claimed @realtime (line 9), but this raises Bad, which allocates the exception
from snakehead import realtime


class Bad(Exception):
    pass


@realtime
def check(n: int) -> None:
    if n < 0:
        raise Bad()
