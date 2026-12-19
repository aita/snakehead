# SPDX-License-Identifier: MIT
"""Eager freeing of big integers (docs/design/integers.md section 7): the programs on which
earlier versions of the rule freed a value that was still held, and the loops it is for. A
freed cell is filled with a pattern in the default profile, so a value read after it was given
back prints as garbage or faults."""

from collections.abc import Iterator
from types import TracebackType

BIG = 2**80


def accumulate(n: int) -> int:
    # from a literal: the old total and each product given back at once
    p = 3**40
    s = 0
    for i in range(n):
        s = s + p * (i + 1)
    return s


def accumulate_aug(n: int) -> int:
    p = 3**40
    s = 0
    for i in range(n):
        s += p * (i + 1)
        s -= p
    return s


def doubled(n: int) -> int:
    s = BIG
    for _ in range(n):
        s += s  # both operands one cell: given back once
    return s


def finally_after_return(k: int) -> int:
    # the finally runs after the return took x: x must not be given back there
    x = BIG * k
    try:
        return x
    finally:
        x = x + 1
        print("finally", x)


class Manager:
    def __enter__(self) -> None:
        pass

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> None:
        print("exit")


def with_after_return(k: int) -> int:
    x = BIG * k
    with Manager():
        x = x * 2
        return x


def chained(a: int, b: int) -> bool:
    # the middle operand is read twice
    return 0 < a * b < BIG * BIG


def keyed(a: int, b: int) -> dict[int, int]:
    d: dict[int, int] = {}
    d[a * b] = 1
    d[a * b] += 1
    return d


def tupled(a: int, b: int) -> tuple[int, int]:
    q, r = divmod(a * b, BIG + 1)
    return q, r


def aliased(k: int) -> list[int]:
    x = BIG * k
    y = x  # x's value is y's too: x is not exclusive
    keep = [x]
    x = x + 1
    keep.append(y)
    keep.append(x)
    return keep


def stored(k: int) -> list[int]:
    out: list[int] = []
    x = BIG * k
    for _ in range(3):
        out.append(x)  # held by the list: x is not exclusive
        x = x * 3
    return out


def captured(k: int) -> int:
    x = BIG * k
    def f() -> int:
        return x + 1

    return f()


def counts(k: int) -> list[int]:
    out: list[int] = []
    for i in range(3):
        t = BIG * (i + k)  # a fresh variable each time round
        t = t * t
        out.append(t % 1000003)
    return out


def squares(a: int, b: int) -> int:
    return (a * b) * (a * b) - (a * b + 1) * (a * b - 1)


def shrinking(k: int) -> list[int]:
    # //=, >>= and %= of an exclusive local; results built in its cell, growing past it and
    # falling back to a small word
    out: list[int] = []
    x = BIG**3 * k
    while x > 1:
        x //= 7
        x = x >> 3
        out.append(x % 1009)
    y = BIG * k
    y = y * y * y  # past its cell's capacity: a new one
    y = y - y  # 0: a small word
    y = y + BIG * BIG
    y %= BIG + 3
    y **= 2
    y <<= 5
    out.append(y + 0)  # read by +: y stays exclusive
    return out


def inplace(n: int) -> int:
    s = BIG * BIG
    for i in range(n):
        s = s * 3
        s = s - BIG
        s = s + s  # both operands one cell
        s = s // 2
    return s


def gen(k: int) -> Iterator[int]:
    x = BIG * k
    for _ in range(3):
        yield x
        x = x + BIG


def main() -> None:
    print(accumulate(1000))
    print(accumulate_aug(1000))
    print(doubled(100))
    print(finally_after_return(3))
    print(with_after_return(5))
    print(chained(BIG, 7), chained(-BIG, 7))
    print(keyed(BIG, 3))
    print(tupled(BIG * 7, BIG))
    print(aliased(2))
    print(stored(2))
    print(captured(4))
    print(counts(1))
    print(squares(BIG, 5))
    print(list(gen(2)))
    print(shrinking(5))
    print(inplace(40))
    big = BIG * 9
    small = big - big
    big = big * big
    print(big, small, -big + big * 2)


main()
