# SPDX-License-Identifier: MIT
# A typed module's NamedTuples, of values only
from typing import NamedTuple


class Split(NamedTuple):
    scheme: str
    netloc: str
    path: str = ""

    def geturl(self) -> str:
        return self.scheme + "://" + self.netloc + self.path

    @property
    def host(self) -> str:
        return self.netloc.lower()


class Pt(NamedTuple):
    x: int
    y: int = 0


def split(s: str) -> Split:
    a, _, b = s.partition("://")
    return Split(a, b)


def pt(x: int) -> Pt:
    return Pt(x)


def pts() -> list[Pt]:
    return [Pt(1), Pt(2, 3)]
