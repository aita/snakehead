# SPDX-License-Identifier: MIT
# The frozen dataclass dynfrozen.py tries to change
from dataclasses import dataclass


@dataclass(frozen=True)
class F:
    a: int
    b: list[int]


def mk() -> F:
    return F(1, [2])
