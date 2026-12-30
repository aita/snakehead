# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""A function checked once for each type it is called with, which calls itself with the others."""
from decimal import Decimal


def product(n, m):
    if n > m:
        return product(m, n)
    elif m == 0:
        return 1
    elif n == m:
        return n
    else:
        return product(n, (n + m) // 2) * product((n + m) // 2 + 1, m)


def main():
    for n in (1, 10, 25):
        print(product(Decimal(n), 0), product(1, n), product(Decimal(1), n), product(1, Decimal(n)))


main()
