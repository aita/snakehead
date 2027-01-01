"""Constants and results past 64 bits: with ints of any size (wraps.txt), and as 64 bits that wrap
(wraps.wrap64.txt, `int = "native"`), where abs(-2**63) is below 0 and x + 1 may be."""


def product(x: int, xs: list[int]) -> int:
    if x < 0 or x > 3:
        return -1
    y = 8 * x
    z = y * 1152921504606846975
    if len(xs) > 2:
        if z + 1 >= 0:
            return xs[x]  # kept: x may be 3
    return -2


def no_factor(k: int, xs: list[int]) -> int:
    i = 0
    while i < len(xs):
        a = (k * 8) * 1152921504606846976
        if 0 <= a and a < len(xs):
            return xs[a]
        i += 1
    return -1


def absolute(x: int, xs: list[int]) -> int:
    y = abs(x)
    if y < len(xs):
        return xs[y]  # kept where an int wraps
    return -1


def next_one(x: int, xs: list[int]) -> int:
    if x > 0:
        y = x + 1
        if y < len(xs):
            return xs[y]  # kept where an int wraps
    return -1


def same_sum(i: int, xs: list[int]) -> int:
    if 0 <= i and i + 1 < len(xs) and 0 <= i + 1:
        return xs[i + 1]  # the same sum of the same values
    return -1


def other_form(a: int, xs: list[int]) -> int:
    if 0 <= -a + 4 < len(xs):
        return xs[abs(a) + 4]  # kept: abs(a) is not -a for an a above 0
    return -1


def fewer(a: int, xs: list[int]) -> int:
    if a <= 0 and 0 <= -a < len(xs):
        return xs[abs(a)]  # proven; kept where an int wraps: -a may be a
    return -1


print(product(2, [7, 8, 9]), no_factor(0, [5]), absolute(-1, [1, 2]), next_one(1, [1, 2, 3]), same_sum(0, [1, 2]), other_form(-1, [1, 2, 3, 4, 5, 6]), fewer(-1, [1, 2]))
