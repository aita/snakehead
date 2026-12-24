# error: 6:9: unsupported operand types Vec and float for /: Vec has no __truediv__
from vectors import Vec


def main(v: Vec) -> None:
    w = v / 2.0
