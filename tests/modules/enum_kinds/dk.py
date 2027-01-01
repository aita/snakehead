# SPDX-License-Identifier: MIT
# snakehead: mode=python
from enum import IntEnum, StrEnum


class K(IntEnum):
    A = 1
    B = 2


class S(StrEnum):
    X = "x"


def pick(n):
    return K(n)
