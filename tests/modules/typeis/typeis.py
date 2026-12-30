# SPDX-License-Identifier: MIT
# Functions of another module whose results are TypeIs[T], T a class that this one does not import
import shapes
from shapes import is_square, made


def main() -> None:
    for k in range(3):
        s = made(k)
        if is_square(s):
            print("square", s.side)
        else:
            print("round", s.r)
        if shapes.is_small(s):
            print(s.side)


main()
