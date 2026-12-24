# error: 6:9: unsupported operand types Cell and Vec for +: Cell.__add__ takes int, Vec has no __radd__
from vectors import Cell, Vec


def main(c: Cell, v: Vec) -> None:
    w = c + v
