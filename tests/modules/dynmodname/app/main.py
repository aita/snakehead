# SPDX-License-Identifier: MIT
# snakehead: mode=python
from .devices import board, SIZE
from . import devices


def play(n):
    if hasattr(board, "beep"):
        board.beep(n)
    else:
        print("silent", board.tone(n))


if hasattr(board, "fixed"):
    fix = board.fixed
else:
    def fix(x):
        return x


def reach(n):
    try:
        if n:
            board.beep(n)
    except AttributeError as e:
        print(e)


play(SIZE)
print(fix(4), hasattr(devices, "board"), hasattr(devices.board, "fixed"))
reach(0)
reach(1)
