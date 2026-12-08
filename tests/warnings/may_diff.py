"""Code whose behaviour may differ from CPython, depending on the run (cpython-may-diff)."""

import math
from collections.abc import Iterator


def fact(n: int) -> int:
    return 1 if n <= 1 else n * fact(n - 1)


def ping(n: int) -> int:
    return 0 if n == 0 else pong(n - 1)


def pong(n: int) -> int:
    return ping(n)


def guarded() -> Iterator[int]:
    try:
        yield 1
    finally:
        print("closed")


def plain() -> Iterator[int]:
    yield 1


def main() -> None:
    print(fact(5), ping(4))
    for v in guarded():
        print(v)
    print(next(plain()))
    s = "abc"
    print(hash(s) == hash(s), hash("x") == hash("x"))
    print(hash((s, 1)) == hash((s, 1)))  # snakehead: ignore[cpython-may-diff]
    x = 0.5
    print(math.sin(x) > 0.0, math.cos(x) > 0.0, math.sin(0.0))
    print((2.0**x) > 1.0, x**2, 4.0**0.5, x**0.5 > 0.0)
    print(hash(x) == hash(x), hash(1.5) == hash(1.5))
    xs = [1.0, x]
    print(xs == [1.0, 0.5], 2.0 in xs, (1.0, x) == (1.0, 0.5))
    pair = (1.0, x)
    print(2.0 in pair)
    print(sorted([3, 1]) == [1, 3])


if __name__ == "__main__":
    main()
