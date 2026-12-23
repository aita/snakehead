"""A cached function takes one level of the recursion limit a call, as in CPython: 900 deep, then an
exception that nothing catches."""

from functools import cache


@cache
def deep(n: int) -> int:
    if n == 0:
        raise KeyError("bottom")
    return 1 + deep(n - 1)


if __name__ == "__main__":
    print("down")
    print(deep(900))
