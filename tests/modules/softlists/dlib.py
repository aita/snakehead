# SPDX-License-Identifier: MIT
"""Typed functions that take lists, for inside.py."""


class Holds:
    def __init__(self, d: dict[str, list[int]]) -> None:
        self.d = d

    def put(self, k: str) -> None:
        self.d[k].append(9)


class Rows:
    def __init__(self, rows: list[list[int]]) -> None:
        self.rows = rows

    def put(self) -> None:
        self.rows[0].append(9)
        self.rows.append([7])


class Pairs:
    def __init__(self, ps: list[tuple[int, str]]) -> None:
        self.ps = ps

    def put(self) -> None:
        self.ps.append((9, "z"))


def in_tuple(x: dict[str, tuple[list[int], int]]) -> None:
    x["a"][0].append(9)


def opt(xs: list[int] | None) -> None:
    if xs is not None:
        xs.append(5)


def some(xs: list[int | None]) -> None:
    xs.append(None)
    xs.append(3)


def turned(rows: list[list[int]]) -> None:
    rows.reverse()
    rows[0].append(1)


def got(x: dict[str, list[int]]) -> None:
    ys = x.get("a")
    if ys is not None:
        ys.append(9)


def each_value(x: dict[str, list[int]]) -> None:
    for ys in x.values():
        ys.append(8)
