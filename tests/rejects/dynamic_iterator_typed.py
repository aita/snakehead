# error: 15:17: an Any value of dynamic code where Iterator[int] is expected: only None, bool, int, float, str, lists of them, dict[str, Any] and objects of classes are converted (narrow it with isinstance)
# SPDX-License-Identifier: MIT
# snakehead: dynamic
from collections.abc import Iterator


def total(xs: Iterator[int]) -> int:
    n = 0
    for x in xs:
        n += x
    return n


def run(xs):
    print(total(xs))


run(iter([1, 2]))
