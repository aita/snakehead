# SPDX-License-Identifier: MIT
"""Ints past 64 bits in the VM: in registers, fields, tuples, lists, dicts, generators, closures
and Anys, kept across collections (the moving stress mode moves their Bigs)."""
from typing import Any


class Account:
    def __init__(self, owner: str, balance: int) -> None:
        self.owner = owner
        self.balance = balance


def fact(n: int) -> int:
    r = 1
    for i in range(2, n + 1):
        r *= i
    return r


def fib_pairs(n: int):  # -> generator of tuples
    a, b = 0, 1
    for _ in range(n):
        yield (a, b)
        a, b = b, a + b


def adder(base: int):
    def add(x: int) -> int:
        return base + x
    return add


def churn(n: int) -> int:
    junk: list[list[int]] = []
    for i in range(n):
        junk.append([i, i * 2, i * 3])
    return len(junk)


def main() -> None:
    big = 2 ** 100
    print(big, -big, big + 1, big - big, big * big)
    print(big // 3, big % 7, -big // 3, -big % 7, big >> 37, 1 << 90)
    print(big & (2 ** 70 - 1), big | 5, big ^ (big + 3), ~big)
    print(big == 2 ** 100, big != big + 1, big < big + 1, big > -big, big >= 1, 3 <= big)
    print(abs(-big), float(big), big / 2 ** 98, 2 ** 64 - 1, -(2 ** 63))
    print(int("123456789012345678901234567890") + 1, str(big)[:10], len(str(fact(30))))
    print(9223372036854775807 + 1, -9223372036854775807 - 2, 4611686018427387904 * 2)

    acct = Account("ann", fact(25))
    t = (fact(22), "x", -fact(21))
    xs = [fact(20 + i) for i in range(5)]
    d = {"a": 2 ** 80, "b": -(2 ** 81)}
    di = {2 ** 70: "seventy", 5: "five"}
    g = fib_pairs(120)
    f = adder(3 ** 50)
    a: Any = 7 ** 40
    n = churn(300)   # collections move what the others hold
    t0, _, t2 = t
    print(acct.balance == fact(25), t0 == fact(22), t2 == -fact(21), n)
    print(xs[4] == fact(24), sum(xs) == fact(20) + fact(21) + fact(22) + fact(23) + fact(24))
    print(d["a"] + d["b"], di[2 ** 70], 2 ** 70 in di, f(1) - 3 ** 50, isinstance(a, int) and a + 1 == 7 ** 40 + 1)
    last = (0, 0)
    for p in g:
        last = p
    l0, l1 = last
    print(l0, l1 - l0)
    acct.balance -= fact(25)
    xs.sort(reverse=True)
    print(acct.balance, xs[0] == fact(24), max(xs) - min(xs) == fact(24) - fact(20))
    total = 0
    for i in range(200):
        total += 2 ** 63 + i
    print(total, total // 200)


main()
