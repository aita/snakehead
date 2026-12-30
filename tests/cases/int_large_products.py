# SPDX-License-Identifier: MIT
"""Products of ints of every number of digits near the multiplication's own steps, and quotients of ints of about one length,
which their top bits tell or do not tell: exact ones, ones just below, of either sign."""


def spread(bits: int, seed: int) -> int:
    x = seed * 0x9E3779B97F4A7C15 + 1
    n = 0
    while n.bit_length() < bits:
        x = (x * 6364136223846793005 + 1442695040888963407) % 2**64
        n = n * 2**64 + x
    return n >> (n.bit_length() - bits)


def folded(n: int) -> int:
    return n % (2**61 - 1)


def products() -> int:
    total = 0
    for a in range(20, 400, 17):
        for b in range(25, 420, 19):
            x, y = spread(a, a + b), spread(b, a * b)
            z = x * y
            total = folded(total * 31 + z)
            if z % x != 0 or z // y != x:
                print("wrong", a, b)
    return total


def filled() -> int:
    total = 0
    for a in range(29, 260, 7):
        for b in (30, 60, 61, 89, 90, 120, 150, 151, 700):
            total = folded(total * 31 + (2**a - 1) * (2**b - 1))
    return total


def quotients() -> int:
    total = 0
    for bits in (70, 90, 91, 150, 330, 1000, 1801):
        for seed in range(40):
            b = spread(bits, seed)
            for q in (0, 1, 2, 9, 10, 1023, 2**29, 2**31 + 5):
                for r in (0, 1, b - 1, b // 2):
                    a = q * b + r
                    for x, y in ((a, b), (-a, b), (a, -b), (-a, -b)):
                        total = folded(total * 31 + x // y)
                        if x // y * y + x % y != x:
                            print("wrong", bits, seed, q)
                    if a // b != q:
                        print("wrong", bits, seed, q)
    return total


def sums() -> int:
    total = 0
    for a in range(60, 400, 13):
        for b in range(59, 400, 29):
            x, y = spread(a, b), spread(b, a)
            for u, v in ((x, y), (2**a - 1, 2**b - 1), (2**a, 1), (2**a, y), (2**a - 1, 1)):
                if u + v - v != u or v - u + u != v or u - v != -(v - u):
                    print("wrong", a, b)
                total = folded(total * 31 + (u + v) * 7 + (u - v))
    return total


def main() -> None:
    print(products(), filled(), quotients(), sums())
    print(-(2**100) // 2**101, 2**100 // -(2**101), -(2**100) // 2**100, 2**100 // (2**100 - 1), (2**100 - 1) // 2**100)
    print((10**300 - 1) // 10**299, -(10**300 - 1) // 10**299, 10**300 // 10**299, -(10**300) // 10**299)


main()
