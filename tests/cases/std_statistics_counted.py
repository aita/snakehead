# SPDX-License-Identifier: MIT
"""mode() and multimode(), by the first value met of those that are the most common; f"{s}" of a str; hex()."""

import statistics


def main() -> None:
    print(statistics.mode([3, 1, 1, 3, 2]), statistics.mode(["b", "a", "a"]), statistics.mode([1.5, 0.0, -0.0]), statistics.mode([True, False, False]))
    print(statistics.multimode([3, 1, 1, 3, 2]), statistics.multimode("abca"), statistics.multimode([0.5]))
    empty: list[int] = []
    print(statistics.multimode(empty))
    try:
        print(statistics.mode(empty))
    except statistics.StatisticsError as e:
        print(e)
    print(statistics.mode([x * x % 7 for x in range(20)]), statistics.mode([10**30, 5, 10**30]))
    s = "text"
    for t in (s, "", "é"):
        same = f"{t}"
        same += "!"
        print(same, t, f"{t}{t}")
    for n in (0, 255, -255, 2**62, 2**63, -(2**80)):
        print(f"{hex(n)}", hex(n), oct(n), bin(n))


main()
