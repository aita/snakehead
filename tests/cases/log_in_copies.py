# SPDX-License-Identifier: MIT
"""The function a log record names, of a call on the last line of a decorator's wrapper: the compiler writes the wrapper
once for each function it is on, and it is `deco.<locals>.inner` in each."""
from collections.abc import Callable
from snakehead import log


class Out:
    def write(self, s: str, /) -> int:
        print(s[s.index('"msg"'):], end="")
        return len(s)


def deco(fn: Callable[[int], int]) -> Callable[[int], None]:
    def inner(x: int) -> None:
        r = fn(x)
        log.info("called", r=r)
    return inner


@deco
def one(x: int) -> int:
    return x + 1


@deco
def two(x: int) -> int:
    return x + 2


log.configure(sink=log.Json(Out()))
one(1)
two(1)
