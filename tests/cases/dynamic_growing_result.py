# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A recursive function whose result holds its own: the type gains a level with each guess, so it is given up.


def nest(n):
    if n:
        return (nest(n - 1), 1)
    return None


def main() -> None:
    print(nest(3))


main()
