# SPDX-License-Identifier: MIT
"""The typed list of a typed object's field reads as a copy in dynamic code: changing the copy is
refused, where CPython changes the field's list (docs/stdlib.md, corpus_test.KNOWN_STDOUT)."""
import loose


class Box:
    def __init__(self, xs: list[int]) -> None:
        self.xs = xs


def main() -> None:
    loose.tries(Box)


main()
