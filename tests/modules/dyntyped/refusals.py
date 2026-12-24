# SPDX-License-Identifier: MIT
"""The typed list of a typed object's field is held by reference in dynamic code, whose changes reach
it; a value that its hint does not take is a TypeError, where CPython stores it (docs/differences.md,
corpus_test.KNOWN_STDOUT)."""

import loose


class Box:
    def __init__(self, xs: list[int]) -> None:
        self.xs = xs
        self.pairs: list[tuple[int, int]] = [(0, 0)]
        self.rows: list[list[int]] = [[0]]


def main() -> None:
    loose.tries(Box)
    loose.refused(Box)


main()
