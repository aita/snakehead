# SPDX-License-Identifier: MIT
# snakehead: mode=python
# An error of dynamic code that nothing catches: CPython's traceback and exit status.


def scale(v, k):
    return v * k + 1


def main():
    print(scale(2, 3))
    print(scale("ab", 2))


if __name__ == "__main__":
    main()
