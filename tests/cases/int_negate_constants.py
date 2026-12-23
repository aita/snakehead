# SPDX-License-Identifier: MIT
# Unary minus of an expression that is no constant but holds one past 64 bits.
def f(a: int, b: int) -> int:
    x = 9 + b
    if x <= b % 5 + 10:
        x = -((-101 * -2305843009213693952) + (4611686018427387904 if a > b else 18446744073709551616))
    return x


def g(n: int) -> list[int]:
    return [-(2**70 + n), -(n * (3 * 2**62)), -(-(2**63) - n), -((2**64 - 1) & n), -(2**40 * 2**40 // (n + 8)), --(2**64 + n)]


for a in (1, 3):
    print(f(a, 2), f(a, 100))
for n in (0, 5, -7, 2**65):
    print(g(n))
