# error: 12:9: expected UserId, got OrderId: write UserId(...) of it
from typing import NewType

UserId = NewType("UserId", int)
OrderId = NewType("OrderId", int)


def f(u: UserId) -> int:
    return u


print(f(OrderId(3)))
