# SPDX-License-Identifier: MIT
"""One allocating loop, named on the command line, to count the collector's share of the instructions
under valgrind --tool=callgrind (bench/str_list/README.md)."""
from __future__ import annotations

import sys

N = 200000


def literal(live: int) -> int:
    ring: list[list[int]] = [[] for _ in range(live)]
    for i in range(N):
        ring[i % live] = [i, i + 1]
    return len(ring[0])


def appended(live: int) -> int:
    ring: list[list[int]] = [[] for _ in range(live)]
    for i in range(N):
        xs: list[int] = []
        for k in range(5):
            xs.append(k)
        ring[i % live] = xs
    return len(ring[0])


def chars(s: str) -> int:
    t = 0
    for _ in range(20):
        for c in s:
            t += ord(c)
    return t


def index(s: str) -> int:
    t = 0
    for _ in range(20):
        for i in range(len(s)):
            t += ord(s[i])
    return t


def main() -> None:
    what = sys.argv[1]
    if what == "literal":
        print(literal(64))
    elif what == "literal_live":
        print(literal(100000))
    elif what == "append":
        print(appended(64))
    elif what == "append_live":
        print(appended(100000))
    elif what == "chars":
        print(chars("あ" * 10000))
    else:
        print(index("あ" * 10000))


main()
