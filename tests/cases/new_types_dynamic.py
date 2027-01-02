# snakehead: mode=python
from typing import NewType

UserId = NewType("UserId", int)


def f(u):
    return u + 1


def g(u: UserId) -> UserId:
    return UserId(u * 2)


print(f(UserId(3)), g(UserId(4)), type(g(UserId(1))), [UserId(2)])
