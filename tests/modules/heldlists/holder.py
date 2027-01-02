# SPDX-License-Identifier: MIT
# snakehead: mode=python


class T:
    def __init__(self):
        self.xs: list[int] = [3, 1]
        self.cs: list[str] = ["a"]


t = T()


def ints():
    return t.xs


def strs():
    return t.cs


def grow(n):
    ints().append(n)
