"""Calls that go back and forth between the program and a loaded module (../through.py)."""
from __future__ import annotations

import sides


def deep(n):
    return 0 if n == 0 else 1 + sides.on(deep, n - 1)


def own(n):
    return 0 if n == 0 else 1 + own(n - 1)


def inner(f):
    return f(1)


def outer(f):
    return inner(f) + 1


def again():
    try:
        sides.boom(0)
    except ZeroDivisionError as e:
        raise ValueError("again") from e


class Kept(Exception):
    def __init__(self, n):
        super().__init__(n, "kept")
        self.n = n


def raises():
    raise Kept(4)
