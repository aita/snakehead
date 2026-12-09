"""CPython's math, time, itertools and abc are built in or frozen: a file beside the program
does not shadow them, whether the program or a standard module imports them. This
directory's math.py is beside this file; Snakehead's statistics imports math too."""

import math
import statistics


def main() -> None:
    empty: list[int] = []
    print(math.fsum([1.0, 2.0]), statistics.mode([1, 1, 2]), statistics.multimode(empty))


if __name__ == "__main__":
    main()
