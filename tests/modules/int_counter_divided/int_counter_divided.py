# SPDX-License-Identifier: MIT
"""// and % of a loop's counter by constants: below 0, past 64 bits, divisors that are no small int."""


def small(a: int, b: int) -> int:
    t = 0
    for i in range(a, b):
        t = t * 3 + i % 12 + i % 7 * (i // 5) - i // 1000 + i % 1
    return t


def large(a: int, b: int) -> list[int]:
    out: list[int] = []
    for i in range(a, b, 3):
        out += [i % 4294967296, i // 4294967296, i % 9223372036854775807, i // 9223372036854775807, i % 4611686018427387905, i // 1]
    return out


def down(a: int, b: int) -> int:
    t = 0
    for i in range(a, b, -7):
        t ^= (i % 60) + (i // 24) * 31
    return t


def from_zero(n: int) -> int:
    t = 0
    for i in range(n):
        t = t * 3 + i % 12 + i % 7 * (i // 5) + i % 1
    return t


def from_below(n: int) -> list[int]:
    out: list[int] = []
    for i in range(-31, n):
        out += [i % 12, i // 12, i % 1000003, i // 1000003, i % 4294967296, i // 4294967296, i // 1]
    return out


def from_least(n: int) -> list[int]:
    out: list[int] = []
    for i in range(-(2**63), n):
        if len(out) > 40:
            break
        out += [i % 12, i // 12, i % 9223372036854775807, i // 9223372036854775807, i // 1]
    return out


def main() -> None:
    print(small(-40, 40), small(0, 25))
    print(from_zero(90), from_below(30), from_least(5))
    for edge in (0, 2**31, 2**61, 2**62, 2**63, 10**25, -(2**31), -(2**62), -(2**63)):
        print(large(edge - 5, edge + 5), small(edge - 9, edge + 9), down(edge + 30, edge - 30))


main()
