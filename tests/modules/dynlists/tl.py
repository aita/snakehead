# SPDX-License-Identifier: MIT
# Typed lists of every depth, as fields, results and parameters, which dynlists.py asks for
class H:
    def __init__(self) -> None:
        self.bs: list[bytes] = [b"a"]
        self.ba: list[bytearray] = [bytearray(b"q")]
        self.xs: list[int] = [1]
        self.nn: list[list[int]] = [[1], [2]]
        self.tt: tuple[list[int], int] = ([1], 2)

    def total(self) -> int:
        n = 0
        for b in self.bs:
            n += len(b)
        for q in self.ba:
            n += len(q)
        return n + sum(self.xs) + len(self.nn) + sum(self.nn[0]) + sum(self.tt[0])

    def rows(self) -> list[list[int]]:
        return self.nn

    def t(self) -> tuple[list[int], int]:
        return self.tt

    def flat(self) -> list[int]:
        return self.xs

    def bflat(self) -> list[bytes]:
        return self.bs

    def opt(self) -> list[list[int]] | None:
        return self.nn

    def tups(self) -> list[tuple[int, list[int]]]:
        return [(1, self.xs)]

    def pairs(self) -> list[tuple[int, str]]:
        return [(1, "a")]


def rows(h: H) -> list[list[int]]:
    return h.nn


def tot(xs: list[list[int]]) -> int:
    return sum(sum(x) for x in xs)
