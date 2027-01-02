# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Names that another module of the program imports and does not define, read through it as in CPython. The rest of the
program has its types all the same."""
import clock
from clock import Shape, sqrt as root

ROWS = [([1.0, 2.0], 3.0), ([4.0, 5.0], 6.0)]


def scaled(by, rows=ROWS):
    total = 0.0
    for xs, m in rows:
        for x in xs:
            total += x * m * by
    return total


def main():
    print(clock.floor(2.5), clock.sqrt(9.0), root(16.0), clock.paths.join("a", "b").replace("\\", "/"))
    print(clock.Shape(3).area(), Shape(4).area(), clock.steps(6), scaled(2.0), scaled(0.5, [([1.0], 1.0)]))


main()
