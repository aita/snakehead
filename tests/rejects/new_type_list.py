# error: 13:20: expected list[UserId], got list[int]
from typing import NewType

UserId = NewType("UserId", int)
OrderId = NewType("OrderId", int)


def f(u: UserId) -> int:
    return u


xs: list[int] = [UserId(1)]
ys: list[UserId] = xs
