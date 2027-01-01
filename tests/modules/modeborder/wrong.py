# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Hints that are not true, which typed code goes by (refused.py)."""


def number(k) -> int:
    return "seven" if k == 0 else k


def text(x) -> str:
    return x


class Held:
    def __init__(self):
        self.n: int = [1, "a"][1]


VALUE: int = ["x", 2][0]
