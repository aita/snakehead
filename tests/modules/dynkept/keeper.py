# SPDX-License-Identifier: MIT
# Typed code that keeps or gives back a list, for dynkept.py


class Keeper:
    def __init__(self, xs: list[int]) -> None:
        self.xs = xs


OWN: list[int] = [1, 2]


def own() -> list[int]:
    return OWN


def same(xs: list[int]) -> list[int]:
    return xs


def pair(xs: list[int]) -> tuple[list[int], int]:
    return xs, 1


def push(xs: list[int], x: int) -> None:
    xs.append(x)


class Both:
    def __init__(self) -> None:
        self.xs: list[int] = [1]
        self.rows: list[list[int]] = [[1]]


class Rows:
    def __init__(self, rows: list[list[int]]) -> None:
        self.rows = rows
