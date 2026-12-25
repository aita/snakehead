# SPDX-License-Identifier: MIT
"""Loops over a dict that their body changes: the RuntimeError at the next step, and none where the size is as it was."""

from collections.abc import Iterator


def grow(d: dict[int, int]) -> int:
    n = 0
    for k in d:
        n += k
        d[k + 10] = 1
    return n


def pairs(d: dict[int, str]) -> None:
    for k, v in d.items():
        print(k, v)
        del d[k]


def gen(d: dict[int, str]) -> Iterator[str]:
    for v in d.values():
        yield v


def swap(d: dict[int, int]) -> None:
    for k in d:
        del d[k]
        d[k + 100] = 1


def comp(d: dict[int, int]) -> list[int]:
    return [d.pop(k) for k in d]


def main() -> None:
    for i in range(5):
        try:
            if i == 0:
                grow({1: 1})
            elif i == 1:
                pairs({1: "a", 2: "b"})
            elif i == 2:
                e = {1: "x", 2: "y"}
                for v in gen(e):
                    e[5] = v
            elif i == 3:
                swap({1: 1, 2: 2})
            else:
                comp({1: 1, 2: 2})
        except RuntimeError as x:
            print(i, x)
    d = {1: 1}
    for k in d.keys():
        d[k] += 1
        if k == 1:
            break
    for k in d:
        d[k] = 7
    print(d)


main()
