# SPDX-License-Identifier: MIT
"""Typed code that keeps a list of the program's (shares_app.py)."""


class Kept:
    def __init__(self, xs: list[int]) -> None:
        self.xs = xs

    def add(self, x: int) -> None:
        self.xs.append(x)
