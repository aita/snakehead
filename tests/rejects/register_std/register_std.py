# error: snakehead.build: register= names bisect, a standard module: only the program's own are registered
import bisect


def f(xs: list[int]) -> int:
    return bisect.bisect(xs, 1)
