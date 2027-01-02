# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A function checked once for each type it is called with, which calls itself with the others."""


class Num:
    def __init__(self, n):
        self.n = n

    def __gt__(self, other):
        return self.n > (other.n if isinstance(other, Num) else other)

    def __lt__(self, other):
        return self.n < (other.n if isinstance(other, Num) else other)

    def __eq__(self, other):
        return self.n == (other.n if isinstance(other, Num) else other)

    def __add__(self, other):
        return Num(self.n + (other.n if isinstance(other, Num) else other))

    def __radd__(self, other):
        return Num(self.n + other)

    def __floordiv__(self, other):
        return Num(self.n // (other.n if isinstance(other, Num) else other))

    def __mul__(self, other):
        return Num(self.n * (other.n if isinstance(other, Num) else other))

    def __rmul__(self, other):
        return Num(self.n * other)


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
        for r in (product(Num(n), 1), product(1, n), product(Num(1), n), product(1, Num(n))):
            print(r.n if isinstance(r, Num) else r, end=" ")
        print()


main()
