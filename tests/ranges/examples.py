# SPDX-License-Identifier: MIT
# The worked examples of docs/design/integers.md 2.8 and the three programs of 2.4, under
# snakehead check --report=ranges (tests/ranges_test.py compares with examples.txt).
from snakehead.types import i32


class Bad(Exception):
    pass


class Player:
    def __init__(self) -> None:
        self.score = 0

    def win(self) -> None:
        self.score += 1  # a field of plain int: none


def check(n: int) -> None:
    if n == 7:
        raise ValueError("seven")


def f(k: int) -> int:  # f(0) returns 10000
    s = 0
    for i in range(1000):
        for s in range(min(k, 5)):  # defines s, but may run zero times: it stops no count
            pass
        for j in range(10):
            s += 1  # [1, 10004]; not [0, 14]
    return s


def g() -> int:  # returns 198
    i = 0
    if i < 1:
        for i in range(100):  # a for target is a definition: the fact i < 1 is dropped
            pass
        return i * 2  # [0, 198]; not [0, 0]
    return 0


def h(n: int) -> int:
    try:
        if n > 100:
            raise Bad()  # an early exit: n <= 100 holds in the rest of the try body
        check(n)  # may raise too
    except Bad:
        pass
    return n * 2  # no range: h(500) gets here with n == 500


def total_of() -> int:
    total = 0
    for i in range(100):
        total += i  # [0, 9900]
    return total


def bounded(xs: list[int], n: int, m: i32) -> int:
    count = 0
    for x in xs:
        if x > 0:
            count += 1  # count 2**60, under an if: [0, 2**60]
    low = n & 0xFF  # [0, 255] whatever n is
    k = n % 10  # [0, 9]
    c = max(0, min(n, 100))  # [0, 100]; held tagged: it gives n back
    w = int(m)  # an i32 read as an int: [-2**31, 2**31 - 1]
    area = w * w  # [-2**62 + 2**31, 2**62]: 64 bits
    cube = area * w * w * 2  # [-2**125, 2**125]: 128 bits
    seventh = cube * cube  # leaves 128 bits: none
    return count + low + k + c + seventh


def narrowed(n: int) -> int:
    if n < 0 or n > 1000:
        return 0  # the if always leaves: after it n >= 0 and n <= 1000
    total = 0
    for i in range(n):  # i is [0, 999], the loop's bound 1000
        total += i * 3  # [0, 2997000]
    return total


def collatz(n: int) -> int:
    x = n  # no range (n is a parameter)
    steps = 0
    while x != 1:
        x = x // 2 if x % 2 == 0 else 3 * x + 1  # x depends on itself through `=`: none
        steps += 1  # `+=` under a while: no count: none
    return steps


def factorial() -> int:
    f = 1
    for i in range(1, 20):
        f *= i  # accumulation by multiplying: none, though the loop is bounded
    return f


def best_row(rows: list[list[i32]]) -> int:
    best = 0
    for row in rows:
        s = 0  # a reset at the top of the outer loop's body
        for v in row:
            s += int(v)  # the count stops at the outer loop: 2**60 times an i32: 128 bits
        if s > best:
            best = s  # best: the hull of 0 and s: 128 bits
    return best


def lcg(n: int) -> int:
    x = 12345
    acc = 0
    for _ in range(n):
        x = (x * 1103515245 + 12345) & 0x7FFFFFFF  # round 1 settles x at [0, 2**31 - 1]
        acc ^= x  # `^=` is no rule: none
    return acc


def main() -> None:
    p = Player()
    p.win()
    print(f(0), g(), h(5), total_of(), bounded([1, -2, 3], 1234, i32(7)), narrowed(10))
    print(collatz(27), factorial(), best_row([[i32(1), i32(2)], [i32(5)]]), lcg(3))


main()
