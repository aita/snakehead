# SPDX-License-Identifier: MIT
# The body of a loop over range(n) is lowered twice, the second time with the counter an int of any
# size, whose division may overflow a float: what the compiler remembers of an expression is not
# carried from the first to the second.


def halves(n: int) -> list[float]:
    return [i / 2 for i in range(n)]


def pairs(n: int) -> list[tuple[float, bool]]:
    return [((i + 1) / 2, i == 1) for i in range(n)]


def loop(n: int) -> float:
    total = 0.0
    for i in range(n):
        total += i / 4
        for j in range(i):
            total += (i + j) / 8 + j / 2
    return total


def past(a: int, b: int) -> list[float]:
    return [i / 2 for i in range(a, b)]


print(halves(4), pairs(3), loop(5))
print(past(2**70, 2**70 + 2))
try:
    print(past(2**1100, 2**1100 + 1))
except OverflowError as e:
    print(e)
