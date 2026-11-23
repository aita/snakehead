"""Moves on a board (a relative import of a sibling, and an absolute one of the package)."""
from enum import Enum

import arcade

from .board import Board


class Move(Enum):
    RIGHT = 1
    DOWN = 2


def walk(b: Board, moves: list[Move]) -> int:
    row = 0
    col = 0
    step = 1
    for m in moves:
        if m == Move.RIGHT:
            col += 1
        else:
            row += 1
        b.put(row % arcade.SIZE, col % arcade.SIZE, step)
        step += 1
    return b.score()
