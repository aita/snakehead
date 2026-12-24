# SPDX-License-Identifier: MIT
"""Constant ints too long to be computed when compiling, by a count near 2**62: left to the run, which never comes."""
from __future__ import annotations

import sys


def shifted() -> int:
    return 1 << 4611686018427387903


def raised() -> int:
    return 3 ** 4611686018427387903 + (-2) ** 2305843009213693952


def main() -> None:
    if len(sys.argv) > 5:
        print(shifted(), raised())
    print(0 << 4611686018427387903, (-1) ** 4611686018427387903, 1 ** 4611686018427387902, -5 >> 4611686018427387903)


main()
