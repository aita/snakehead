# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Storing over a member of an Enum by its name: the AttributeError, and the member stays."""

from enum import Enum


class Color(Enum):
    RED = 1
    BLUE = 2


def put(c, n, v):
    try:
        setattr(c, n, v)
    except AttributeError as e:
        print("AttributeError", e)


put(Color, "RED", 5)
put(Color, "BLUE", Color.RED)
try:
    Color.RED = 7
except AttributeError as e:
    print("AttributeError", e)
print(Color.RED.value, Color.BLUE)
print(getattr(Color, "RED"))
