# error: 16:12: == on P | Q is not supported yet: a member's values cannot be compared as CPython does, or equal those of another
# SPDX-License-Identifier: MIT
from typing import NamedTuple


class P(NamedTuple):
    x: int


class Q(NamedTuple):
    x: int


def same(a: P | Q, b: P | Q) -> bool:
    # P(1) == Q(1) under CPython: tuples
    return a == b


print(same(P(1), Q(1)))
