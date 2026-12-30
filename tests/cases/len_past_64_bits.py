# SPDX-License-Identifier: MIT
"""len() and bool() of an object whose __len__ gives an int past 64 bits, or one below 0."""

import sys


class Sized:
    def __init__(self, n: int) -> None:
        self.n = n

    def __len__(self) -> int:
        return self.n


def show(x: Sized) -> None:
    try:
        print(len(x))
    except (OverflowError, ValueError) as e:
        print(type(e).__name__, e)
    try:
        len(x)
        print(bool(x))
    except (OverflowError, ValueError) as e:
        print(type(e).__name__, e)


show(Sized(3))
show(Sized(sys.maxsize))
show(Sized(sys.maxsize + 1))
show(Sized(-1))
show(Sized(-sys.maxsize * 4))
