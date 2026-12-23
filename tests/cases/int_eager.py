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


def fib(n: int) -> int:
    # moves: a takes b's value, b takes t's, each source reset (no read before it is assigned)
    a = 0
    b = 1
    for _ in range(n):
        t = a + b
        a = b
        b = t
    return a


def moved_then_read(k: int, flag: bool) -> int:
    # b read on one path after a = b: no move (a and b share the value)
    b = BIG * k
    a = b
    if flag:
        b = b + 1
    return a + b


def moved_in_loop(n: int) -> int:
    # y read at the top of the next round: not a move
    y = BIG * 3
    total = 0
    for i in range(n):
        total = total + y
        x = y
        y = x + i
    return total + y


def moved_then_break(n: int) -> int:
    # a = b, then a break past b's next assignment: b is read after the loop, no move
    b = BIG
    a = 0
    for i in range(n):
        a = b
        if i == 2:
            break
        b = a * 2
    return a + b


def declared_in_loop(n: int) -> int:
    # y declared by the loop's body: declared before the loop, each round's value given back
    total = 0
    for i in range(n):
        y = BIG + i
        total = total + (y & 255)
    return total


def divided(k: int) -> int:
    # // and % of owned operands
    q = (BIG * k + 1) // (BIG + k)
    r = (BIG * k + 7) % (BIG * 3)
    return q + r


def divided_by_zero(k: int) -> str:
    # an owned operand of a // that raises: given back, and the error as CPython's
    try:
        return str((BIG * k + 1) // (k - k))
    except ZeroDivisionError as e:
        return str(e)


def large(n: int) -> int:
    # large objects (over 256 bytes): released into their class, and a run's pages
    x = 3 ** 2000
    for i in range(n):
        x = x * 7 + i
    y = 5 ** 40000
    y = y * 3
    return (x + y) % 1000003


def gen(k: int) -> Iterator[int]:
    x = BIG * k
    for _ in range(3):
        yield x
        x = x + BIG


def fib_pairs(n: int) -> int:
    # a parallel assignment of exclusive locals: the old b moves to a, the old a is given back
    a = 0
    b = 1
    for _ in range(n):
        a, b = b, a + b
    return a


def rotations(n: int) -> list[int]:
    # three targets moved around, a swap, a literal item and a new value
    a = BIG + 1
    b = BIG * 2
    c = BIG * 3
    for _ in range(n):
        a, b, c = b, c, a
        a, b = b, a
        c, a = a * 2 - a, 5
        a, c = c + BIG, a
    return [a, b, c]


def raising(n: int) -> list[int]:
    # an item that raises: no target changed, nothing given back
    a = BIG * 3
    b = BIG * 5
    out: list[int] = []
    for d in range(n, -2, -1):
        try:
            a, b = b // d, a + b
        except ZeroDivisionError:
            out.append(-1)
        out.append(a % 1000003)
    return out + [b % 1000003]


def held_elsewhere(n: int) -> list[int]:
    # a target that a list also holds: not exclusive, so neither target is
    keep: list[int] = []
    a = BIG + 2
    b = BIG + 3
    for _ in range(n):
        keep.append(a)
        a, b = b, a + b
    return [x % 1000003 for x in keep] + [a % 1000003, b % 1000003]


def packed(bits: int) -> int:
    # x = (x << k) | y with x.bit_length() in the loop's condition: x exclusive, the | built
    # in the shift's new cell (bigint.cpp or_into)
    x = 1
    state = 88172645463325252
    while x.bit_length() < bits:
        state = (state * 6364136223846793005 + 1442695040888963407) % (2**64)
        x = (x << 61) | (state >> 3)
    return x % 1000003 + x.bit_length()


def masked_or(n: int) -> int:
    # (x << k) | constant: owned, as any |; (x << k) & mask stays the unchecked shift
    x = BIG
    for _ in range(n):
        x = (x << 7) | 5
    y = (x << 3) & 255
    return x % 1000003 + y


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
    print(fib(300), fib(1))
    print(moved_then_read(2, True), moved_then_read(2, False))
    print(moved_in_loop(5))
    print(moved_then_break(5), moved_then_break(1))
    print(declared_in_loop(50))
    print(divided(5))
    print(divided_by_zero(3))
    print(large(50))
    big = BIG * 9
    small = big - big
    big = big * big
    print(big, small, -big + big * 2)
    print(fib_pairs(400) % 1000003, fib_pairs(2), rotations(7), raising(3), held_elsewhere(6))
    print(packed(20000), packed(10), masked_or(40), masked_or(0))


main()
