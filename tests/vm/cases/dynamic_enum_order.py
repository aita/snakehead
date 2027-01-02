# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""_order_ in an Enum's class."""
from enum import Enum


class A(Enum):
    _order_ = "x y, z"
    x = 1
    y = 2
    z = 3
    w = 1


class B(Enum):
    _order_ = ["p", "q", "r"]
    p = 1
    q = 1
    r = 2


print(list(A), list(B), B.q)
