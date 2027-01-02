# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A typed module's frozen dataclass: dynamic code cannot set its fields, and copies it
import copy

import fzm


def main():
    n = [fzm.mk()][0]
    try:
        n.a = 3
    except AttributeError as e:
        print(type(e).__name__, e)
    print(n)
    try:
        setattr(n, "a", 3)
    except AttributeError as e:
        print(type(e).__name__, e)
    print(n)
    # (a copy's fields are set all the same)
    c, d = copy.copy(n), copy.deepcopy([n, n])
    print(c, c == n, c is n, d, d[0] is d[1], d[0] is n)


main()
