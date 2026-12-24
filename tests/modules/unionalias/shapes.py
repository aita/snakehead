# SPDX-License-Identifier: MIT
"""Classes, an alias and flags that main.py's unions name."""

from enum import Flag


class Square:
    def __init__(self, side: int) -> None:
        self.side = side


class Circle:
    def __init__(self, radius: int) -> None:
        self.radius = radius


class Perm(Flag):
    R = 1
    W = 2


Shape = Square | Circle
LOW = 1
HIGH = 4
