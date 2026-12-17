# SPDX-License-Identifier: MIT
# Facts from comparisons (docs/design/integers.md 2.4): where each holds, where each is dropped.


def branches(n: int) -> int:
    t = 0
    if n < 10:
        t = n + 1  # n is at most 9
    else:
        t = n - 1  # n is at least 10
    if 0 <= n <= 5:
        t += n  # a chain: [0, 5]
    if n > 3 and n < 8:
        t += n * 2  # both parts of `and`: [4, 7]
    if n < 0 or n > 50:
        return t
    t += n * 3  # neither part of `or` held: [0, 50]
    if not n >= 20:
        t += n * 4  # `not` swaps: [0, 19]
    if n != 7:
        t += 1
    else:
        t += n * 5  # `!=` gives `==` where it does not hold: [7, 7]
    return t


def asserted(n: int) -> int:
    assert 0 <= n < 100
    return n * n  # [0, 9801]


def looped(n: int) -> int:
    i = n
    while i > 0:
        i = i // 2  # the loop defines i: no fact on i in it or after it
    k = 0
    while k < 10:
        k += 1
    m = n
    while m < 1000:
        if m == 7:
            break
        m = m + 1
    return i + k + m  # after their loops: i <= 0, k >= 10; m's loop has a break: nothing


def dropped(xs: list[int], a: int) -> int:
    b = a
    if b < 10:
        b = 5  # b is defined: the fact b < 10 is dropped
        c = b * 2  # none: b has one range, the hull of `a` (none) and 5
        return c
    lo = 0
    if a < len(xs):
        xs = []  # xs is defined: the fact a < len(xs) is dropped
        return a * 2  # no range
    return lo


def selected(n: int, flag: bool) -> int:
    x = n if 0 <= n < 10 else 0  # the conditional expression: [0, 9]; held tagged (it gives n back)
    y = n * 2 if n < 5 and n > -5 else 1  # [-8, 8]
    return x + y


def through_with(n: int) -> int:
    if n > 100:
        return 0
    try:
        k = n  # still n <= 100 here
    except ValueError:
        k = 0
    return k + n  # the try defines k: n's fact was gained before it, and stays


def loop_flow(n: int) -> int:
    i = 0
    t = 0
    while i < 10:
        i = i + 5
        t = i * 2  # i is defined above: the fact i < 10 no longer holds (i may be 14)
    u = 0
    for j in range(10):
        if n < 0:
            continue
        u = n * 2  # the if always leaves: n >= 0 holds in the rest of the body
    return t + u


def main() -> None:
    print(branches(3), branches(7), branches(30), branches(60), branches(-2))
    print(asserted(9), looped(12), dropped([1, 2], 1), dropped([], 20), selected(4, True), through_with(9))
    print(loop_flow(3), loop_flow(-1))


main()
