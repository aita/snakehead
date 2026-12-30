# SPDX-License-Identifier: MIT
# snakehead: dynamic
from .devices import board


def init():
    if not hasattr(board, "beep"):
        return "none"
    board.beep(1)
    return "some"


print(init())
