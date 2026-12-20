# SPDX-License-Identifier: MIT
"""A yield's and a yield from's value into a global and into a variable a closure captures:
stored where the variable lives, after the generator resumes."""
from collections.abc import Callable, Generator
total = 0
last = ""


def acc() -> Generator[int, int, None]:
    global total
    while True:
        total = yield total


def inner() -> Generator[int, None, str]:
    yield 1
    return "done"


def outer() -> Generator[int, None, None]:
    global last
    last = yield from inner()


def captured() -> Generator[int, int, None]:
    n = 0

    def show() -> int:
        return n

    while n < 30:
        n = yield show()
    print("captured", show())


def main() -> None:
    g = acc()
    next(g)
    g.send(5)
    print(total, g.send(7), total)
    for v in outer():
        print("v", v)
    print(last)
    c = captured()
    print(next(c), c.send(10), c.send(20))
    try:
        c.send(40)
    except StopIteration:
        print("stopped")


if __name__ == "__main__":
    main()
