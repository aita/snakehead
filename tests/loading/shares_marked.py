# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Marked as dynamic code, though it is an ordinary module as well (shares_app.py)."""


class Bag:
    def __init__(self) -> None:
        self.items: list[int] = []
        self.by: dict[str, list[int]] = {}

    def put(self, xs: list[int]) -> list[int]:
        self.items = xs
        self.by["x"] = xs
        return xs


def make() -> Bag:
    return Bag()


def join(xs: list[str], *more: list[str]) -> list[str]:
    for m in more:
        xs.extend(m)
    return xs
