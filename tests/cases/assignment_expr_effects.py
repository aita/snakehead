# SPDX-License-Identifier: MIT
"""Assignment expressions under @noraise and @noalloc, in a method, and of a name a closure reads
before it is assigned."""

from snakehead.pragma import noalloc, noraise


@noraise
def low(x: int) -> int:
    if (y := x & 7) > 3 and (z := y & 3) != 0:
        return y + z
    return y


@noalloc
def sm(x: float) -> float:
    return (y := x * 2.0) + y


class Later:
    def __init__(self) -> None:
        self.n = 2

    def run(self) -> int:
        return self.n + (n := self.n + 1) + n


def late() -> None:
    def show() -> int:
        return value

    try:
        print(show())
    except NameError as e:
        print(e)
    value: int = 3
    print((value := 4), show())


print(low(6), low(3), sm(1.5), Later().run())
late()
