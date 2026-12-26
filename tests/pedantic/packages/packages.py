# SPDX-License-Identifier: MIT
# pedantic_test: --cpython-diff-warnings=error
# pedantic_test: --cpython-diff-warnings=off --always-raises-warnings=off
# An installed package is not the program's to mend: no option raises a tag there, and one that turns it off does
from pack import half, two


def mine() -> float:
    return 2


print(mine(), two())
try:
    print(1 // 0)
except ZeroDivisionError:
    print("zero")
try:
    print(half(1))
except ZeroDivisionError:
    print("zero")
