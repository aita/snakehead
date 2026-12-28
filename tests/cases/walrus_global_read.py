# SPDX-License-Identifier: MIT
# A module variable that `:=` sets in an expression, a comprehension's too, read in a function.
import sys


def get() -> int:
    return k


def two() -> int:
    return last


print([(k := v) for v in range(3)])
print(get())
if len(sys.argv) > 9 or (last := 4) > 3:
    print(1)
print(two())
if len(sys.argv) > 9 and (late := 4) > 3:
    print(1)


def three() -> int:
    return late


try:
    print(three())
except NameError as e:
    print(e)
print([[(late := a + b) for a in range(2)] for b in range(2)], three())
