# SPDX-License-Identifier: MIT
# The range of a local (docs/design/integers.md 2.5, 2.6): the hull of its definitions,
# rounds, rule 3's counts; held as a machine integer or tagged, and the conversions (2.7).
from typing import Iterator


def hulls(n: int) -> int:
    a = 3
    if n > 0:
        a = 10  # a: the hull of 3 and 10
    b = a * a  # [9, 100]
    c = b - a  # [-1, 97]
    return c


def counted(xs: list[int]) -> int:
    up = 0
    down = 100
    for i in range(10):
        up += i  # 10 times [0, 9]
        if i > 5:
            down -= 2 * i  # under an if: 10 times [12, 18], down to none: [-80, 100]
    for x in xs:
        up += 1  # 2**60 more
    return up + down


def reset_in_loop() -> int:
    best = 0
    for i in range(1000):
        run = 0  # the count of run stops here: 50 per outer pass
        for j in range(50):
            run += 1
        best = max(best, run)  # best depends on itself through `=`: none
    return best


def unbounded(n: int, g: Iterator[int]) -> int:
    s = 0
    for v in g:
        s += 1  # a for over a generator has no bound
    t = 0
    for i in range(n):
        t += 1  # range(n) of a parameter: no bound
    u = 0
    for i in range(n & 0xFF):
        u += 2  # range(n & 0xFF): at most 255 times
    return s + t + u


def mutual(n: int) -> int:
    a = 0
    b = 1
    for _ in range(10):
        a, b = b, a + b  # an unpacking: none
    p = 1
    q = 2
    for _ in range(10):
        p = q & 0xF  # p and q depend on each other; the & settles p in round 1
        q = p + 1  # then q in round 2
    return a + b + p + q


def held(n: int, xs: list[int]) -> int:
    big = (n & 0xFF) << 70  # [0, 255 * 2**70]: 128 bits
    xs.append(big)  # converted to a plain int: may allocate
    small = n & 0xFFFF  # inside the small range: no allocation
    xs.append(small)
    sel = max(small, n)  # a selection of a tagged operand: tagged
    return big  # converted


def main() -> None:
    print(hulls(1), counted([1, 2]), reset_in_loop(), unbounded(3, iter([1, 2])), mutual(5), held(5, []))


main()
