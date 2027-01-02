# SPDX-License-Identifier: MIT
"""Typed functions that other threads' lists of python mode are given to."""


class Stack:
    def __init__(self, items: list[int]) -> None:
        self.items = items

    def push(self, x: int) -> None:
        self.items.append(x)


def sort_it(xs: list[int]) -> None:
    xs.sort()


def add(xs: list[int], x: int) -> None:
    xs.append(x)


def total(xs: list[int]) -> int:
    return sum(xs)


def names(xs: list[str]) -> None:
    xs.append("typed")
