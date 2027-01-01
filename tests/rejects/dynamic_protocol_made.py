# error: 12:13: HasX is a Protocol: it cannot be made
# snakehead: mode=python
from typing import Protocol, runtime_checkable


@runtime_checkable
class HasX(Protocol):
    x: int


def f():
    return [HasX()]


print(f())
