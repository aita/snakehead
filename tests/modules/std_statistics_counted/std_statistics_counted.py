# SPDX-License-Identifier: MIT
"""mode() and multimode(), by the first value met of those that are the most common; f"{s}" of a str; hex()."""

import statistics


def modes() -> None:
    a = [3, 1, 1, 3, 2]
    print(statistics.mode(a))
    print(statistics.multimode(a))
    b = ["b", "a", "a"]
    print(statistics.mode(b))
    c = [1.5, 0.0, -0.0]
    print(statistics.mode(c))
    d = [True, False, False]
    print(statistics.mode(d))
    e = [10**30, 5, 10**30]
    print(statistics.mode(e))
    f = [x * x % 7 for x in range(20)]
    print(statistics.mode(f))
    print(statistics.multimode("abca"))
    print(statistics.multimode([0.5]))


def nothing() -> None:
    empty: list[int] = []
    print(statistics.multimode(empty))
    try:
        print(statistics.mode(empty))
    except statistics.StatisticsError as e:
        print(e)


def texts(s: str) -> None:
    same = f"{s}"
    same += "!"
    print(same)
    print(s)


def numbers(n: int) -> None:
    print(hex(n))
    print(oct(n))
    print(bin(n))


modes()
nothing()
for text in ("text", "", "é"):
    texts(text)
for number in (0, 255, -255, 2**62, 2**63, -(2**80)):
    numbers(number)
