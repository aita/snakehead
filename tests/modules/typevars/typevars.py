# SPDX-License-Identifier: MIT
# snakehead: mode=python
from more import T, twice


def first(x: T) -> T:
    return twice(x)[0]


print(first(3), first("a"), twice(1.5))
