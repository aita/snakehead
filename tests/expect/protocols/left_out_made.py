# expect: TypeError: Half cannot be made: it has no m of its own, which the Protocol P among its bases leaves without a body
# expect-line: 23
"""An object of a class that leaves out a method of its Protocol, made of a type[C]: CPython makes it, and its m gives None for the
int that it names."""

from typing import Protocol


class P(Protocol):
    def m(self) -> int: ...


class Half(P):
    def twice(self) -> int:
        return 2 * self.m()


class Full(Half):
    def m(self) -> int:
        return 4


def build(c: type[Half]) -> Half:
    return c()


print(build(Full).twice())
print(build(Half).twice())
