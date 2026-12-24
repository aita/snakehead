# SPDX-License-Identifier: MIT
"""Defaults computed where the def runs, and a class attribute, of a module with an __all__."""

__all__ = ["K", "early", "f", "late"]


def _w() -> int:
    return 7


W = _w()


class K:
    size = W * 2

    def __init__(self, xs: list[int] = []) -> None:
        self.xs = xs


def f(w: int = W, *, xs: list[int] = [1]) -> int:
    xs.append(w)
    return len(xs)


def early(xs: list[int] = [5]) -> int:
    return late(xs)


def late(xs: list[int] = [6]) -> int:
    xs.append(0)
    return len(xs)
