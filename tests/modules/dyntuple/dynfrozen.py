# SPDX-License-Identifier: MIT
# snakehead: dynamic
# A typed module's frozen dataclass: dynamic code cannot set its fields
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


main()
